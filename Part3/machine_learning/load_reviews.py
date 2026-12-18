"""Import P3 prediction CSV into existing P2 MySQL, after upload and SQL 04.
Preserves P2 examples by assigning separate, generated ProductIDs.
Run as a single writer; passwords are prompted, not saved.
"""
import argparse, getpass
from pathlib import Path
import pandas as pd
import mysql.connector

def main():
    parser=argparse.ArgumentParser(); parser.add_argument('--host',default='localhost'); parser.add_argument('--port',type=int,default=3306); parser.add_argument('--user',default='root'); parser.add_argument('--csv',default=str(Path(__file__).resolve().parents[1]/'results/reviews_analyzed.csv')); parser.add_argument('--uploaded',action='store_true',help='Confirm exact CSV has been uploaded to curated/reviews/p3_v1/reviews_analyzed.csv'); a=parser.parse_args()
    if not a.uploaded: parser.error('Upload the exact CSV to ADLS first, then pass --uploaded.')
    path=Path(a.csv); df=pd.read_csv(path)
    assert df.source_row_number.tolist()==list(range(1,len(df)+1)) and df.rating.isin(range(1,6)).all() and df.sentiment_score.between(-1,1).all() and df.sentiment_label.isin(['negative','neutral','positive']).all()
    c=mysql.connector.connect(host=a.host,port=a.port,user=a.user,password=getpass.getpass('MySQL password: '),database='retail_eda',charset='utf8mb4'); cur=c.cursor()
    try:
        cur.execute("SELECT CategoryID FROM Category WHERE CategoryName=%s AND ParentCategoryID IS NULL ORDER BY CategoryID LIMIT 1",('Public Review Dataset',)); row=cur.fetchone()
        if row: category=row[0]
        else:
            cur.execute('INSERT INTO Category(CategoryName,ParentCategoryID) VALUES (%s,NULL)',('Public Review Dataset',)); category=cur.lastrowid
        source='P2_PUBLIC_REVIEWS'
        cur.execute('SELECT ExternalProductID, ProductID FROM ProductSourceMap WHERE SourceSystem=%s',(source,)); mapping=dict(cur.fetchall())
        for ext in sorted(df.clothing_id.unique()):
            ext=str(int(ext))
            if ext not in mapping:
                cur.execute('INSERT INTO Product(ProductName,CategoryID,Brand,UnitPrice,Status) VALUES (%s,%s,NULL,NULL,NULL)',(f'Public review clothing {ext}',category)); pid=cur.lastrowid
                cur.execute('INSERT INTO ProductSourceMap VALUES (%s,%s,%s)',(source,ext,pid)); mapping[ext]=pid
        cur.execute("""INSERT INTO DataLakeObject(StorageAccount,ContainerName,ObjectPath,ZoneName,ContentType,FileFormat,SourceName,RecordCount,FileSizeBytes)
          VALUES ('retaileda2026','retail-lake','curated/reviews/p3_v1/reviews_analyzed.csv','curated','review','csv','P3 model predictions v1',%s,%s)
          ON DUPLICATE KEY UPDATE RecordCount=%s,FileSizeBytes=%s""",(len(df),path.stat().st_size,len(df),path.stat().st_size))
        cur.execute("SELECT ObjectID FROM DataLakeObject WHERE StorageAccount='retaileda2026' AND ContainerName='retail-lake' AND ObjectPath='curated/reviews/p3_v1/reviews_analyzed.csv'"); object_id=cur.fetchone()[0]
        rows=[(mapping[str(int(r.clothing_id))],int(r.rating),int(r.recommended_ind),int(r.positive_feedback_count),None if pd.isna(r.title) else str(r.title)[:255],object_id,int(r.source_row_number),float(r.sentiment_score),str(r.sentiment_label)) for r in df.itertuples()]
        query='''INSERT INTO ProductReview(ProductID,Rating,IsRecommended,PositiveFeedbackCnt,ReviewTitle,ObjectID,SourceRowNumber,SentimentScore,SentimentLabel) VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s) ON DUPLICATE KEY UPDATE ProductID=VALUES(ProductID), Rating=VALUES(Rating), IsRecommended=VALUES(IsRecommended), PositiveFeedbackCnt=VALUES(PositiveFeedbackCnt), ReviewTitle=VALUES(ReviewTitle), SentimentScore=VALUES(SentimentScore), SentimentLabel=VALUES(SentimentLabel)'''
        for i in range(0,len(rows),500): cur.executemany(query,rows[i:i+500])
        cur.execute('SELECT COUNT(*),COUNT(DISTINCT ProductID) FROM ProductReview WHERE ObjectID=%s',(object_id,)); counts=cur.fetchone(); assert counts==(len(df),df.clothing_id.nunique()),counts
        c.commit(); print('Committed review count, product count:',counts)
    except Exception: c.rollback(); raise
    finally: cur.close(); c.close()
if __name__=='__main__': main()
