"""Use a fresh retail_p4_test* schema. Tests exercise real InnoDB transactions."""
import json
import unittest
from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4
from sqlalchemy import select, text, event
from settings import SCHEMA, ROOT, INBOX
if not SCHEMA.startswith("retail_p4_test"):
    raise RuntimeError("Use a new DB_NAME beginning retail_p4_test and run init_db.py first.")
from app import app
from db import Session, engine, QualityCase, ReviewEvent, ModelRun
from commerce import checkout, quote, payload, resolve, catalog_query
import pipeline


def scalar(sql):
    with Session() as s:
        return s.scalar(text(sql))


def sku(ext):
    with Session() as s:
        return next(x.VariantID for x in s.execute(catalog_query()) if x.ext==ext)


def make(ext,qty=1,channel="pickup",code=""):
    with Session() as s:
        return dict(payload(quote(s,sku(ext),qty,channel,code)),request=uuid4().hex)


class Workflow(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if scalar("SELECT COUNT(*) FROM Checkout") or scalar("SELECT COUNT(*) FROM ModelRun")!=1:
            raise RuntimeError("Initialize a fresh test schema.")

    def test_01_catalog(self):
        queries=[]
        def record(*args):
            queries.append(args[2])
        event.listen(engine,"before_cursor_execute",record)
        try:
            with Session() as s:
                rows=s.execute(catalog_query()).all()
            self.assertEqual((len(rows),len(queries)),(6,1))
        finally:
            event.remove(engine,"before_cursor_execute",record)
        self.assertEqual(scalar("SELECT COUNT(*) FROM ProductReview"),22644)

    def test_02_intake_and_replay(self):
        old=make("1055")
        e=json.loads((ROOT/"examples/fit-001.json").read_bytes())
        pipeline.put(e)
        self.assertIn("Published",pipeline.sync())
        pipeline.put(e)
        self.assertIn("No new",pipeline.sync())
        self.assertEqual(scalar("SELECT COUNT(*) FROM ModelRun"),2)
        self.assertEqual(scalar("SELECT COUNT(*) FROM ReviewEvent"),1)
        self.assertEqual(scalar("SELECT COUNT(*) FROM QualityCase WHERE Status='Open'"),1)
        self.assertEqual(scalar("SELECT COUNT(*) FROM ProductReview"),22645)
        with self.assertRaises(ValueError):
            checkout(old,True)
        with self.assertRaises(ValueError):
            pipeline.put({**e,"rating":3})
        with self.assertRaises(ValueError):
            pipeline.put({**e,"rating":9})
        self.assertEqual(scalar("""SELECT COUNT(*) FROM v_product_review_summary v
             LEFT JOIN ProductReviewSummary s USING(ProductID)
             WHERE s.ProductID IS NULL OR NOT (s.ReviewCount=v.ReviewCount AND
             s.AvgRating <=> v.AvgRating AND s.PctRecommended <=> v.PctRecommended AND
             s.AvgSentiment <=> v.AvgSentiment)"""),0)

    def test_03_holdout_exclusion(self):
        import pandas as pd
        df=pd.read_csv(pipeline.BASE_CSV)
        dup=df[df.model_split=="test"].iloc[0]
        pipeline.put(dict(event_id="duplicate",rating=2,clothing_id="1079",
                          text=dup.review_text.upper(),recommended=False))
        pipeline.sync()
        self.assertEqual(scalar("SELECT FitRows FROM ModelRun ORDER BY RunID DESC LIMIT 1"),18113)
        self.assertEqual(scalar("SELECT COUNT(*) FROM ReviewEvent"),2)
        self.assertEqual(scalar("SELECT COUNT(*) FROM ProductReview"),22646)

    def test_04_decision_price_and_replay(self):
        old=make("1055",2,code="EDIT10")
        key=scalar("SELECT MIN(CaseID) FROM QualityCase")
        resolve(key,"Published","Please check the waist measurement.","Associate")
        with self.assertRaises(ValueError):
            resolve(key,"Dismissed","","Associate")
        with self.assertRaises(ValueError):
            checkout(old,True)
        q=make("1055",2,code="EDIT10")
        self.assertEqual(q["case"],key)
        self.assertEqual(q["amount"],"132.19")
        oid=checkout(q,True)
        self.assertEqual(checkout(q,True),oid)
        self.assertEqual(scalar("SELECT COUNT(*) FROM Checkout"),1)
        self.assertEqual(scalar("SELECT Remaining FROM Checkout"),6)
        self.assertEqual(scalar("""SELECT COUNT(*) FROM Checkout JOIN Orders USING(OrderID)
             JOIN Payment USING(OrderID) WHERE Amount=TotalAmount AND TotalAmount=132.19"""),1)

    def test_05_decline_and_invalid_quote(self):
        q=make("1078")
        with self.assertRaises(ValueError):
            checkout(q,False)
        self.assertEqual(scalar("""SELECT QuantityOnHand FROM Inventory JOIN ProductVariant USING(VariantID)
                            WHERE StoreID=2 AND SKU='ED-1078-M'"""),8)
        self.assertEqual(scalar("SELECT COUNT(*) FROM Checkout"),1)
        for qty,code in [(0,""),(9,""),(1,"BAD")]:
            with self.assertRaises(ValueError):
                make("1078",qty,code=code)

    def test_06_delivery(self):
        q=make("1055",channel="delivery")
        oid=checkout(q,True)
        self.assertEqual(q["amount"],"81.44")
        self.assertEqual(scalar(f"""SELECT COUNT(*) FROM Shipment JOIN ShipmentItem USING(ShipmentID,OrderID)
                            JOIN OrderAddress USING(OrderID) WHERE OrderID={oid}"""),1)

    def test_07_competing_buyers(self):
        def attempt(q):
            try:
                return checkout(q,True)
            except ValueError:
                return None
        requests=[make("1079",8),make("1079",8)]
        with ThreadPoolExecutor(max_workers=2) as pool:
            orders=list(pool.map(attempt,requests))
        self.assertEqual(sum(o is not None for o in orders),1)
        self.assertEqual(scalar("""SELECT QuantityOnHand FROM Inventory JOIN ProductVariant USING(VariantID)
                              WHERE StoreID=2 AND SKU='ED-1079-M'"""),0)

    def test_08_bad_request(self):
        with app.test_client() as cli:
            self.assertEqual(cli.post("/quote").status_code,400)
            with cli.session_transaction() as session:
                token=session["token"]
            self.assertEqual(cli.post("/checkout",data=dict(token=token,quote="broken")).status_code,409)
            for url in ["/","/runs","/orders","/desk","/intake"]:
                self.assertEqual(cli.get(url).status_code,200)

    def test_09_mutated_source(self):
        path=INBOX/"fit-001.json"
        original=path.read_bytes()
        try:
            path.write_text(json.dumps({**json.loads(original),"rating":4}))
            with self.assertRaises(ValueError):
                pipeline.sync()
            self.assertEqual(scalar("SELECT COUNT(*) FROM ModelRun"),3)
        finally:
            path.write_bytes(original)


    def test_10_publication_rollback(self):
        from unittest.mock import patch
        original=pipeline.register
        def fail_after_staging(s,path,kind,rows=None):
            if kind=="review":
                raise ValueError("Injected write failure")
            return original(s,path,kind,rows)
        pipeline.put(dict(event_id="fault",rating=4,clothing_id="1078",
                          text="The fit was lovely and the material was soft.",recommended=True))
        with patch.object(pipeline,"register",side_effect=fail_after_staging):
            with self.assertRaisesRegex(ValueError,"Injected"):
                pipeline.sync()
        self.assertEqual(scalar("SELECT COUNT(*) FROM ModelRun"),3)
        self.assertEqual(scalar("SELECT COUNT(*) FROM ProductReview"),22646)
        self.assertEqual(scalar("SELECT SUM(ReviewCount) FROM ProductReviewSummary"),22646)
        self.assertIn("Published",pipeline.sync())
        self.assertEqual(scalar("SELECT COUNT(*) FROM ModelRun"),4)
        self.assertEqual(scalar("SELECT COUNT(*) FROM ProductReview"),22647)

    def test_11_unmapped_product(self):
        pipeline.put(dict(event_id="unmapped",rating=5,clothing_id="9876543",
                          text="Nice color and good quality.",recommended=True))
        with self.assertRaisesRegex(ValueError,"unknown clothing"):
            pipeline.sync()
        self.assertEqual(scalar("SELECT COUNT(*) FROM ModelRun"),4)
        (INBOX/"unmapped.json").unlink()


if __name__=="__main__":
    unittest.main()
