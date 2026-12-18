"""Reproduce P3 sentiment training locally or on an Azure ML compute instance."""
import argparse, hashlib, json, platform, re
from pathlib import Path
import joblib
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
import sklearn
from sklearn.model_selection import StratifiedGroupKFold
from sklearn.pipeline import Pipeline
from sklearn.feature_extraction.text import TfidfVectorizer
from sklearn.linear_model import LogisticRegression
from sklearn.naive_bayes import MultinomialNB
from sklearn.dummy import DummyClassifier
from sklearn.metrics import accuracy_score, f1_score, recall_score, classification_report, ConfusionMatrixDisplay
from sklearn.base import clone
LABELS=['negative','neutral','positive']
def main(input_path, output):
    output=Path(output); output.mkdir(parents=True, exist_ok=True)
    df=pd.read_csv(input_path)
    df.insert(0,'source_row_number',np.arange(1,len(df)+1))
    if df.review_text.isna().any() or not df.rating.isin(range(1,6)).all():
        raise ValueError('Unexpected missing text or invalid rating; inspect source before training.')
    df['rating_label']=df.rating.map({1:'negative',2:'negative',3:'neutral',4:'positive',5:'positive'})
    X=df.review_text.astype(str); y=df.rating_label
    groups=X.map(lambda s: re.sub(r'\s+',' ',s.casefold()).strip())
    folds=list(StratifiedGroupKFold(n_splits=5,shuffle=True,random_state=42).split(X,y,groups))
    test=folds[0][1]; val=folds[1][1]; train=np.setdiff1d(np.arange(len(df)),np.r_[test,val]); dev=np.r_[train,val]
    def pipe(clf): return Pipeline([('tfidf',TfidfVectorizer(max_features=20000,ngram_range=(1,2),min_df=2)),('classifier',clf)])
    candidates={'Logistic regression':pipe(LogisticRegression(max_iter=1000,class_weight='balanced',random_state=42)), 'Multinomial naive Bayes':pipe(MultinomialNB())}
    def metrics(yt,p): return {'accuracy':float(accuracy_score(yt,p)), 'macro_f1':float(f1_score(yt,p,average='macro',labels=LABELS,zero_division=0)), 'negative_recall':float(recall_score(yt,p,labels=['negative'],average='macro',zero_division=0))}
    validation={}
    for name,model in candidates.items():
        model.fit(X.iloc[train],y.iloc[train]); validation[name]=metrics(y.iloc[val],model.predict(X.iloc[val]))
    best=max(validation,key=lambda n:validation[n]['macro_f1'])
    model=clone(candidates[best]).fit(X.iloc[dev],y.iloc[dev]); pred=model.predict(X.iloc[test])
    baseline=DummyClassifier(strategy='most_frequent').fit(np.zeros((len(dev),1)),y.iloc[dev])
    base=metrics(y.iloc[test],baseline.predict(np.zeros((len(test),1))))
    report=classification_report(y.iloc[test],pred,labels=LABELS,output_dict=True,zero_division=0)
    metadata={'input_sha256':hashlib.sha256(Path(input_path).read_bytes()).hexdigest(),'rows':len(df),'products':int(df.clothing_id.nunique()),'label_counts':y.value_counts().to_dict(),'split_sizes':{'train':len(train),'validation':len(val),'test':len(test)},'validation':validation,'selected_model':best,'test':metrics(y.iloc[test],pred),'test_majority_baseline':base,'test_classification_report':report,'versions':{'python':platform.python_version(),'scikit-learn':sklearn.__version__,'pandas':pd.__version__,'joblib':joblib.__version__},'score_definition':'P(positive)-P(negative)','seed':42}
    (output/'model_metrics.json').write_text(json.dumps(metadata,indent=2))
    joblib.dump(model,output/'sentiment_model.joblib')
    ConfusionMatrixDisplay.from_predictions(y.iloc[test],pred,labels=LABELS,cmap='Blues',colorbar=False,xticks_rotation=20)
    plt.title('Held-out test set | '+best); plt.tight_layout(); plt.savefig(output/'confusion_matrix.png',dpi=180); plt.close()
    probs=model.predict_proba(X); classes=list(model.classes_)
    df['sentiment_label']=model.predict(X); df['sentiment_score']=(probs[:,classes.index('positive')]-probs[:,classes.index('negative')]).round(3)
    df['model_split']='train'; df.loc[val,'model_split']='validation'; df.loc[test,'model_split']='test'
    df.to_csv(output/'reviews_analyzed.csv',index=False)
    summary=df.groupby('clothing_id').agg(review_count=('review_id','size'),avg_rating=('rating','mean'),avg_sentiment=('sentiment_score','mean'),negative_count=('sentiment_label',lambda s:(s=='negative').sum()),recommendation_rate=('recommended_ind','mean')).reset_index()
    summary['negative_percentage']=100*summary.negative_count/summary.review_count
    summary.to_csv(output/'product_sentiment_summary.csv',index=False,float_format='%.4f')
    df.loc[test,['source_row_number','review_id','rating_label','sentiment_label']].to_csv(output/'test_predictions.csv',index=False)
    print(json.dumps(metadata,indent=2))
if __name__=='__main__':
    root=Path(__file__).resolve().parents[1]
    parser=argparse.ArgumentParser(); parser.add_argument('--input',default=root/'data/reviews_clean.csv'); parser.add_argument('--output',default=root/'results'); a=parser.parse_args(); main(a.input,a.output)
