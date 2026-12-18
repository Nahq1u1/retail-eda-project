"""Append-only review ingestion and synchronous, versioned model publication.

Run once with 'python pipeline.py' or poll a directory with '--watch 30'.
A local file mirror represents the additional lake partitions used by Part IV.
"""
import argparse
from decimal import Decimal
import hashlib
import json
import logging
import os
import re
import time
from pathlib import Path
from tempfile import NamedTemporaryFile

import joblib
import numpy as np
import pandas as pd
from sklearn.base import clone
from sklearn.metrics import f1_score, recall_score
from sqlalchemy import select, text
from threadpoolctl import threadpool_limits

from settings import BASE_CSV, BASE_HASH, BASE_MODEL, MODEL_HASH, LAKE, INBOX, SCHEMA, SOURCE
from db import (engine, Session, ModelRun, ProductReview, DataLakeObject,
                ProductSourceMap, ReviewEvent, QualityCase)

LABELS = ["negative", "neutral", "positive"]
RATINGS = dict(enumerate(["negative","negative","neutral","positive","positive"], 1))
FIELDS = {"event_id","clothing_id","rating","recommended","text"}


def digest(data):
    return hashlib.sha256(data).hexdigest()


def validate(e):
    if not isinstance(e,dict) or set(e)!=FIELDS:
        raise ValueError("Unexpected review fields.")
    if not isinstance(e["event_id"],str) or not re.fullmatch("[a-z0-9-]{1,48}",e["event_id"]):
        raise ValueError("Use a lowercase ID of up to 48 letters, digits or hyphens.")
    if not isinstance(e["clothing_id"],str) or not re.fullmatch("[0-9]{1,10}",e["clothing_id"]):
        raise ValueError("Clothing ID must be a numeric string.")
    if type(e["rating"]) is not int or e["rating"] not in RATINGS or type(e["recommended"]) is not bool:
        raise ValueError("Enter a whole rating from 1 to 5 and a recommendation.")
    msg=e["text"]
    if not isinstance(msg,str) or not 8<=len(msg.strip())<=4000 or "\x00" in msg:
        raise ValueError("Review text must contain 8 to 4,000 characters.")
    return e


def canonical(e):
    return json.dumps(validate(e),sort_keys=True,ensure_ascii=False).encode("utf8")


def put(e):
    """Publish a complete event without overwriting a previous input."""
    data=canonical(e)
    INBOX.mkdir(parents=True,exist_ok=True)
    target=INBOX/(e["event_id"]+".json")
    with NamedTemporaryFile(dir=INBOX,delete=False) as fp:
        fp.write(data)
    try:
        os.link(fp.name,target)
    except FileExistsError:
        if canonical(json.loads(target.read_bytes()))!=data:
            raise ValueError("Event ID already belongs to another review.")
    finally:
        Path(fp.name).unlink(missing_ok=True)


def scan(mapping,known):
    events={}
    INBOX.mkdir(parents=True,exist_ok=True)
    for path in sorted(INBOX.glob("*.json")):
        try:
            if path.is_symlink() or path.stat().st_size>50000:
                raise ValueError()
            e=validate(json.loads(path.read_bytes()))
            if e["event_id"]!=path.stem or e["clothing_id"] not in mapping:
                raise ValueError()
        except (ValueError,OSError) as error:
            raise ValueError("Invalid event file or unknown clothing ID. Check the local inbox.") from error
        events[path.stem]=e
    hashes={k:digest(canonical(e)) for k,e in events.items()}
    if any(hashes.get(k)!=h for k,h in known.items()):
        raise ValueError("An accepted source was removed or edited. Restore the original event.")
    return events,hashes


def load_verified(path,checksum):
    # Only project-owned binary models are accepted. Never load a user-uploaded pickle.
    import io
    payload=path.read_bytes()
    if digest(payload)!=checksum:
        raise ValueError("Unexpected model checksum.")
    return joblib.load(io.BytesIO(payload))


def score(model,messages):
    probs=model.predict_proba(messages)
    names=list(model.classes_)
    scores=(probs[:,names.index("positive")]-probs[:,names.index("negative")]).round(3)
    if set(names)!=set(LABELS) or not np.isfinite(scores).all() or (abs(scores)>1).any():
        raise ValueError("Invalid model output.")
    return np.asarray(names)[probs.argmax(axis=1)],scores


def normalized(msg):
    return " ".join(msg.casefold().split())


@threadpool_limits.wrap(limits=1)
def train(events,previous):
    # Keep the actual P3 test groups fixed. Ratings create targets only.
    if digest(BASE_CSV.read_bytes())!=BASE_HASH:
        raise ValueError("Part III baseline changed.")
    base=pd.read_csv(BASE_CSV,keep_default_na=False)
    if len(base)!=22641 or not base.source_row_number.eq(np.arange(1,22642)).all():
        raise ValueError("Unexpected Part III row order.")
    extra=pd.DataFrame(list(events.values()))
    messages=pd.concat([base.review_text,extra.text],ignore_index=True)
    y=pd.concat([base.rating,extra.rating],ignore_index=True).map(RATINGS)
    test=base.index[base.model_split=="test"]
    excluded=set(messages.loc[test].map(normalized))
    fit=~messages.map(normalized).isin(excluded)
    if len(test)!=4529 or fit.iloc[:len(base)].sum()!=18112:
        raise ValueError("Holdout overlap. Check the Part III split.")
    # First score the incoming data with the active model, starting with the P3 artifact.
    first=score(previous,extra.text)
    candidate=clone(previous).fit(messages[fit],y[fit])
    labels,scores=score(candidate,messages)
    metrics=dict(MacroF1=float(f1_score(y[test],labels[test],labels=LABELS,average="macro",zero_division=0)),
                 NegativeRecall=float(recall_score(y[test],labels[test],labels=["negative"],
                                                    average="macro",zero_division=0)),
                 FitRows=int(fit.sum()),ReviewRows=len(messages))
    snapshot=pd.DataFrame({"source":["p3/"+str(i) for i in base.source_row_number]+list(events),
                           "label":labels,"score":scores,"fit":fit})
    return candidate,metrics,snapshot,first


def register(s,path,kind,rows=None):
    obj=DataLakeObject(StorageAccount="local",ContainerName=SCHEMA,
        ObjectPath=path.relative_to(LAKE).as_posix(),ZoneName=path.relative_to(LAKE).parts[0],
        ContentType=kind,FileFormat=path.suffix[1:],SourceName="Part IV local lake",
        RecordCount=rows,FileSizeBytes=path.stat().st_size)
    s.add(obj)
    s.flush()
    return obj.ObjectID


def publish(s,source_hash,events,hashes,mapping,known,previous):
    candidate,metrics,snap,first=train(events,previous)
    out=LAKE/"curated"/source_hash
    out.mkdir(parents=True,exist_ok=True)
    binary=out/"sentiment.joblib"
    csv=out/"scores.csv"
    joblib.dump(candidate,binary)
    snap.to_csv(csv,index=False)
    run=ModelRun(SourceHash=source_hash,ModelHash=digest(binary.read_bytes()),
                 ModelObjectID=register(s,binary,"ml_model"),SnapshotID=register(s,csv,"analytics",len(snap)),
                 NewRows=len(events)-len(known),**metrics)
    s.add(run)
    s.flush()
    # Stage only keys & scores. Merge all changed facts in one joined update.
    s.execute(text("""CREATE TEMPORARY TABLE tmp_p4_scores (
        RowNum INT PRIMARY KEY, NewLabel VARCHAR(10), NewScore DECIMAL(4,3)) ENGINE=InnoDB"""))
    try:
        for i in range(0,22641,1000):
            chunk=snap.iloc[i:min(i+1000,22641)]
            s.execute(text("INSERT INTO tmp_p4_scores VALUES (:i,:label,:score)"),
                      [dict(i=j+1,label=str(l),score=float(v)) for j,l,v in
                       zip(chunk.index,chunk.label,chunk.score)])
        oid=s.get(ModelRun,1).SnapshotID
        s.execute(text("""UPDATE ProductReview r JOIN tmp_p4_scores t ON t.RowNum=r.SourceRowNumber
          SET r.SentimentLabel=t.NewLabel,r.SentimentScore=t.NewScore
          WHERE r.ObjectID=:base AND NOT (r.SentimentLabel <=> t.NewLabel
           AND r.SentimentScore <=> t.NewScore)"""),{"base":oid})
        count=s.scalar(text("""SELECT COUNT(*) FROM ProductReview r JOIN tmp_p4_scores t
          ON t.RowNum=r.SourceRowNumber WHERE r.ObjectID=:base AND
          r.SentimentLabel=t.NewLabel AND r.SentimentScore=t.NewScore"""),{"base":oid})
        if count!=22641:
            raise ValueError("Part III review reconciliation failed.")
    finally:
        s.execute(text("DROP TEMPORARY TABLE IF EXISTS tmp_p4_scores"))
    existing=dict(s.execute(select(ReviewEvent.EventKey,ProductReview)
                   .join(ProductReview,ProductReview.ReviewID==ReviewEvent.ReviewID)).all())
    cases=set(s.scalars(select(QualityCase.ReviewID)))
    for j,(key,e) in enumerate(events.items()):
        review=existing.get(key)
        if review is None:
            oid=register(s,INBOX/(key+".json"),"review",1)
            review=ProductReview(ProductID=mapping[e["clothing_id"]],ObjectID=oid,SourceRowNumber=1,
                                 Rating=e["rating"],IsRecommended=e["recommended"],PositiveFeedbackCnt=0)
            s.add(review)
            s.flush()
            s.add(ReviewEvent(EventKey=key,BodyHash=hashes[key],ReviewID=review.ReviewID,
                              FirstRun=run.RunID,InitialLabel=str(first[0][j]),InitialScore=float(first[1][j])))
        row=snap.iloc[22641+j]
        review.SentimentLabel=str(row.label)
        review.SentimentScore=Decimal(str(row.score))
        if row.label=="negative" and review.ReviewID not in cases:
            s.add(QualityCase(ReviewID=review.ReviewID,OpenedRun=run.RunID,Status="Open"))
    s.flush()
    # Calling sp_refresh_review_summary would commit the caller's transaction.
    # Use its set-based body inline so scores, cases and summary publish together.
    s.execute(text("DELETE FROM ProductReviewSummary"))
    s.execute(text("""INSERT INTO ProductReviewSummary
          SELECT ProductID,ReviewCount,AvgRating,PctRecommended,AvgSentiment,NOW()
          FROM v_product_review_summary"""))
    if s.scalar(text("SELECT SUM(ReviewCount) FROM ProductReviewSummary"))!=len(snap)+3:
        raise ValueError("Summary reconciliation failed.")
    return f"Published run {run.RunID} with {run.NewRows} new review(s)."


def sync():
    # A connection-scoped lock prevents two pollers from publishing conflicting snapshots.
    with engine.connect() as lock:
        args={"key":"ingest:"+SCHEMA}
        if lock.scalar(text("SELECT GET_LOCK(:key, 60)"),args)!=1:
            raise ValueError("Worker busy. The next poll will retry.")
        try:
            with Session.begin() as s:
                known=dict(s.execute(select(ReviewEvent.EventKey,ReviewEvent.BodyHash)).all())
                mapping=dict(s.execute(select(ProductSourceMap.ExternalProductID,ProductSourceMap.ProductID)
                             .where(ProductSourceMap.SourceSystem==SOURCE)).all())
                events,hashes=scan(mapping,known)
                active=s.scalar(select(ModelRun).order_by(ModelRun.RunID.desc()).limit(1))
                if digest(BASE_CSV.read_bytes())!=BASE_HASH:
                    raise ValueError("Restore the immutable Part III data.")
                if not hashes.keys()-known.keys():
                    return "No new reviews. No model or database changes."
                source_hash=digest((BASE_HASH+json.dumps(hashes,sort_keys=True)).encode())
                path=BASE_MODEL if active.RunID==1 else LAKE/s.get(DataLakeObject,active.ModelObjectID).ObjectPath
                model=load_verified(path,MODEL_HASH if active.RunID==1 else active.ModelHash)
                return publish(s,source_hash,events,hashes,mapping,known,model)
        finally:
            lock.execute(text("SELECT RELEASE_LOCK(:key)"),args)


def watch(seconds):
    while True:
        try:
            logging.info(sync())
        except Exception as error:
            logging.error("Sync failed (%s). Check inbox and database. Will retry.",type(error).__name__)
        time.sleep(seconds)


if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("--watch",type=int,help="Poll interval in seconds")
    p.add_argument("--add",type=Path,help="Append one JSON event")
    args=p.parse_args()
    logging.basicConfig(level=logging.INFO)
    if args.add:
        put(json.loads(args.add.read_bytes()))
    if args.watch:
        watch(max(args.watch,2))
    else:
        print(sync())
