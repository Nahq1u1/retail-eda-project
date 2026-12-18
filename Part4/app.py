"""Run the local demo with python app.py. This is a single-operator course application."""
import hmac
import json
import os
import secrets
from threading import Thread
from uuid import uuid4

from flask import (Flask, abort, flash, redirect, render_template, request, session, url_for)
from itsdangerous import URLSafeTimedSerializer, BadSignature
from sqlalchemy import select, func, text
from sqlalchemy.exc import SQLAlchemyError

import commerce as shop
import pipeline
from settings import INBOX, ITEMS, SOURCE, LAKE
from db import (Session, Orders, OrderItem, Payment, Checkout, Shipment, ReviewEvent,
                ModelRun, QualityCase as C, ProductReview as R, ProductSourceMap as M,
                ProductReviewSummary as S, ProductVariant as V, DataLakeObject as D)

app=Flask(__name__)
app.config.update(SECRET_KEY=os.getenv("APP_SECRET") or secrets.token_hex(32),
                  SESSION_COOKIE_SAMESITE="Lax",MAX_CONTENT_LENGTH=65536,
                  TRUSTED_HOSTS=["localhost","127.0.0.1","[::1]"])
signer=URLSafeTimedSerializer(app.secret_key,salt="price-quote")

@app.before_request
def csrf():
    session.setdefault("token",secrets.token_hex(24))
    if request.method=="POST" and not hmac.compare_digest(session["token"].encode(),
                                                          request.form.get("token","").encode()):
        abort(400)

@app.context_processor
def shared():
    return dict(items=ITEMS,token=session["token"])


@app.template_filter("usd")
def usd(value):
    return f"${value:,.2f}"


@app.errorhandler(ValueError)
@app.errorhandler(BadSignature)
def rejected(error):
    message="Quote expired or invalid. Please request a new quote." if isinstance(error,BadSignature) else str(error)
    return render_template("error.html",message=message),409


@app.errorhandler(SQLAlchemyError)
def failed(error):
    app.logger.error("Transaction failed (%s)",type(error).__name__)
    return render_template("error.html",message="Database operation failed. Check the connection and retry."),503


@app.get("/")
def catalog():
    with Session() as s:
        rows=s.execute(shop.catalog_query().order_by(V.SKU)).all()
        choices={x.ext:x for x in rows if x.StoreID==2}
        online={x.ext:x.QuantityOnHand for x in rows if x.StoreID==3}
        return render_template("catalog.html",choices=choices,online=online,run=shop.current_run(s))


@app.post("/quote")
def price():
    with Session() as s:
        q=shop.quote(s,request.form.get("variant",type=int),request.form.get("qty",type=int),
                     request.form.get("channel"),request.form.get("code","").strip().upper())
        signed=signer.dumps(dict(shop.payload(q),request=uuid4().hex))
        return render_template("quote.html",q=q,signed=signed)


@app.post("/checkout")
def pay():
    data=signer.loads(request.form["quote"],max_age=900)
    oid=shop.checkout(data,request.form.get("payment")=="approve")
    return redirect(url_for("receipt",order_id=oid),303)


@app.get("/orders")
@app.get("/orders/<int:order_id>")
def receipt(order_id=None):
    with Session() as s:
        stmt=(select(Orders,Checkout,OrderItem,Payment,V,Shipment,C)
              .select_from(Checkout).join(Orders,Orders.OrderID==Checkout.OrderID)
              .join(OrderItem,OrderItem.OrderID==Orders.OrderID)
              .join(V,V.VariantID==OrderItem.VariantID).join(Payment,Payment.OrderID==Orders.OrderID)
              .outerjoin(Shipment,Shipment.OrderID==Orders.OrderID)
              .outerjoin(C,C.CaseID==Checkout.CaseID))
        if order_id:
            stmt=stmt.where(Orders.OrderID==order_id)
        rows=s.execute(stmt.order_by(Orders.OrderID.desc()).limit(20)).all()
        if order_id and not rows:
            abort(404)
        return render_template("orders.html",rows=rows,order_id=order_id)


@app.route("/intake",methods=["GET","POST"])
def intake():
    if request.method=="POST":
        ext=request.form["clothing_id"]
        if ext not in ITEMS:
            raise ValueError("Select a demo product.")
        pipeline.put(dict(event_id=request.form["event_id"].strip(),clothing_id=ext,
                      rating=request.form.get("rating",type=int),text=request.form["message"].strip(),
                      recommended=request.form.get("recommended")=="yes"))
        flash(pipeline.sync())
        return redirect(url_for("runs"),303)
    with Session() as s:
        return render_template("intake.html",event_id="shop-"+uuid4().hex[:10],run=shop.current_run(s))


@app.post("/sync")
def sync():
    flash(pipeline.sync())
    return redirect(url_for("runs"),303)


@app.get("/runs")
def runs():
    with Session() as s:
        runs=s.scalars(select(ModelRun).order_by(ModelRun.RunID.desc()).limit(10)).all()
        recent=s.execute(select(ReviewEvent,R,M.ExternalProductID)
                 .join(R,ReviewEvent.ReviewID==R.ReviewID)
                 .join(M,(M.ProductID==R.ProductID)&(M.SourceSystem==SOURCE))
                 .order_by(ReviewEvent.FirstRun.desc(),ReviewEvent.EventKey).limit(5)).all()
        return render_template("runs.html",runs=runs,recent=recent,
                               products=s.scalar(select(func.count()).select_from(M).where(M.SourceSystem==SOURCE)))


@app.get("/desk")
def desk():
    with Session() as s:
        rows=s.execute(select(C,R,ReviewEvent,M.ExternalProductID,S)
             .join(R,C.ReviewID==R.ReviewID).join(ReviewEvent,ReviewEvent.ReviewID==R.ReviewID)
             .join(M,(M.ProductID==R.ProductID)&(M.SourceSystem==SOURCE))
             .join(S,S.ProductID==R.ProductID)
             .order_by((C.Status=="Open").desc(),C.CaseID.desc()).limit(25)).all()
        messages={}
        for case,review,event,ext,summary in rows:
            try:
                e=json.loads((INBOX/(event.EventKey+".json")).read_bytes())
                if pipeline.digest(pipeline.canonical(e))!=event.BodyHash:
                    raise ValueError("Review integrity check failed.")
                messages[case.CaseID]=e["text"]
            except (OSError,ValueError):
                messages[case.CaseID]=None
        return render_template("desk.html",rows=rows,messages=messages)


@app.post("/cases/<int:case_id>")
def decide(case_id):
    shop.resolve(case_id,request.form.get("status"),request.form.get("advice",""),request.form.get("reviewer",""))
    flash("Decision recorded. Published advice appears on the next quote.")
    return redirect(url_for("desk"),303)


if __name__=="__main__":
    seconds=int(os.getenv("POLL_SECONDS","30"))
    if seconds>0:
        Thread(target=pipeline.watch,args=(seconds,),daemon=True).start()
    app.run(host="127.0.0.1",port=int(os.getenv("PORT","5050")),debug=False,use_reloader=False)
