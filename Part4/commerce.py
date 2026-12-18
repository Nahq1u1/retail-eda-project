"""Quote, checkout and staff decisions. All amounts are decimal USD."""
from datetime import datetime
from decimal import Decimal, ROUND_HALF_UP
from uuid import uuid4

from sqlalchemy import select, func, and_
from db import (Session, ProductVariant as V, ProductSourceMap as M, Inventory as I,
                ProductReview as R, ProductReviewSummary as S, QualityCase as C,
                ModelRun, Orders, Checkout, Payment, InventoryTransaction, OrderItem,
                Promotion, OrderPromotion, Shipment, ShipmentItem, OrderAddress)
from settings import ITEMS, SOURCE

ZERO=Decimal("0.00")
CHANNELS={"pickup":(2,"Union Square pickup"), "delivery":(3,"Home delivery")}


def money(n):
    return Decimal(n).quantize(Decimal(".01"),rounding=ROUND_HALF_UP)


def current_run(s):
    return s.scalar(select(ModelRun).order_by(ModelRun.RunID.desc()).limit(1))


def catalog_query():
    # One projected join for both channels and all three demo products.
    return (select(M.ExternalProductID.label("ext"),V.VariantID,V.ProductID,V.SKU,V.Color,
                   V.Size,V.PriceOverride,I.StoreID,I.QuantityOnHand,S.ReviewCount,
                   S.AvgSentiment,S.AvgRating)
            .select_from(V).join(I,I.VariantID==V.VariantID)
            .join(M,and_(M.ProductID==V.ProductID,M.SourceSystem==SOURCE))
            .join(S,S.ProductID==M.ProductID)
            .where(V.SKU.in_([f"ED-{k}-M" for k in ITEMS]),I.StoreID.in_([2,3])))


def quote(s,variant,qty,channel,code=""):
    if channel not in CHANNELS or type(qty)!=int or not 1<=qty<=10:
        raise ValueError("Choose a channel and 1 to 10 units.")
    store,name=CHANNELS[channel]
    row=s.execute(catalog_query().where(V.VariantID==variant,I.StoreID==store)).one_or_none()
    if not row or qty>row.QuantityOnHand:
        raise ValueError("Insufficient stock. Change quantity or fulfillment.")
    subtotal=money(row.PriceOverride*qty)
    discount=ZERO
    promo=None
    if code:
        promo=s.scalar(select(Promotion).where(Promotion.PromoCode==code,
                 Promotion.Status=="Active",Promotion.StartDate<=func.now(),
                 Promotion.EndDate>=func.now(),Promotion.DiscountType=="Percentage"))
        if not promo or not 0<=promo.DiscountValue<=100:
            raise ValueError("Promotion is unavailable.")
        discount=money(subtotal*promo.DiscountValue/100)
    tax=money((subtotal-discount)*Decimal("0.08"))
    shipping=ZERO if store==2 else money(8)
    negative=s.scalar(select(func.count()).select_from(R).where(R.ProductID==row.ProductID,
                                                              R.SentimentLabel=="negative"))
    advice=s.scalar(select(C).join(R,R.ReviewID==C.ReviewID)
                    .where(R.ProductID==row.ProductID,C.Status=="Published")
                    .order_by(C.ReviewedAt.desc(),C.CaseID.desc()).limit(1))
    return dict(item=row,title=ITEMS[row.ext],qty=qty,channel=channel,fulfillment=name,
                subtotal=subtotal,discount=discount,tax=tax,shipping=shipping,code=code,
                promo=promo.PromotionID if promo else None,total=subtotal-discount+tax+shipping,
                negative=negative,advice=advice,run=current_run(s).RunID)


def payload(q):
    # A signed quote pins fulfillment, model and advice as well as price.
    return {"variant":q["item"].VariantID,"qty":q["qty"],"channel":q["channel"],
            "code":q["code"],"amount":str(q["total"]),"run":q["run"],
            "case":q["advice"].CaseID if q["advice"] else None,
            "unit":str(q["item"].PriceOverride),"promo":q["promo"]}


def checkout(data,approved):
    store=CHANNELS[data["channel"]][0]
    with Session.begin() as s:
        # First read is a current locking read. Two buyers cannot both sell the last unit.
        stock=s.scalar(select(I).where(I.StoreID==store,I.VariantID==data["variant"]).with_for_update())
        old=s.get(Checkout,data["request"])
        if old:
            return old.OrderID
        q=quote(s,data["variant"],data["qty"],data["channel"],data["code"])
        if payload(q)!={k:v for k,v in data.items() if k!="request"}:
            raise ValueError("Price or review information changed. Request a fresh quote.")
        stock.QuantityOnHand-=q["qty"]
        s.flush()
        if not approved:
            raise ValueError("Simulated payment declined. Stock was released and no sale was saved.")
        now=datetime.now()
        online=store==3
        order=Orders(StoreID=1 if online else 2,CustomerID=1 if online else None,
                     Channel="Online" if online else "In-store",OrderDate=now,
                     OrderStatus="Paid",Subtotal=q["subtotal"],DiscountAmount=q["discount"],
                     TaxAmount=q["tax"],ShippingFee=q["shipping"])
        s.add(order)
        s.flush()
        oid=order.OrderID
        s.refresh(order,attribute_names=["TotalAmount"])
        if order.TotalAmount!=q["total"]:
            raise ValueError("Generated total did not match quote.")
        s.add_all([
            OrderItem(OrderID=oid,LineNumber=1,VariantID=stock.VariantID,Quantity=q["qty"],
                      UnitPrice=q["item"].PriceOverride),
            InventoryTransaction(StoreID=store,VariantID=stock.VariantID,TransactionType="Sale",
                       QuantityChange=-q["qty"],TransactionDate=now,ReferenceType="Order",ReferenceID=str(oid)),
            Payment(OrderID=oid,PaymentMethod="Demo",PaymentStatus="Paid",PaymentDate=now,Amount=q["total"]),
            Checkout(RequestID=data["request"],OrderID=oid,RunID=data["run"],CaseID=data["case"],
                     Remaining=stock.QuantityOnHand)])
        if q["promo"]:
            s.add(OrderPromotion(OrderID=oid,PromotionID=q["promo"],DiscountApplied=q["discount"]))
        if online:
            s.add(OrderAddress(OrderID=oid,AddressType="Shipping",RecipientName="Ann Lee",
                               Street="55 Bank St",City="New York",State="NY",Zip="10003"))
            pack=Shipment(OrderID=oid,CarrierID=1,TrackingNumber="DEMO-"+uuid4().hex[:10].upper(),
                          ShipmentStatus="Packed")
            s.add(pack)
            s.flush()
            s.add(ShipmentItem(ShipmentID=pack.ShipmentID,OrderID=oid,LineNumber=1,ShippedQuantity=q["qty"]))
        return oid


def resolve(case_id,status,note,reviewer):
    if status not in ("Published","Dismissed") or not 1<=len(reviewer.strip())<=60:
        raise ValueError("Enter a reviewer and choose an action.")
    if status=="Published" and not 5<=len(note.strip())<=220:
        raise ValueError("A published note must be 5 to 220 characters.")
    with Session.begin() as s:
        case=s.get(C,case_id,with_for_update=True)
        if not case or case.Status!="Open":
            raise ValueError("This case is no longer open.")
        case.Reviewer=reviewer.strip()
        case.Status=status
        case.Advice=note.strip() if status=="Published" else None
        case.ReviewedAt=datetime.now()
