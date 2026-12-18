"""Run on Azure compute with authenticated Azure identity and blob data permissions."""
import argparse
from pathlib import Path
from azure.identity import DefaultAzureCredential
from azure.storage.blob import BlobServiceClient
from train_sentiment import main

def run():
    p=argparse.ArgumentParser(); p.add_argument('--workdir',default='azure_p3_run'); a=p.parse_args()
    root=Path(a.workdir); root.mkdir(exist_ok=True,parents=True)
    container=BlobServiceClient('https://retaileda2026.blob.core.windows.net',credential=DefaultAzureCredential()).get_container_client('retail-lake')
    inp=root/'reviews_clean.csv'; inp.write_bytes(container.download_blob('curated/reviews/reviews_clean.csv').readall())
    output=root/'results'; main(inp,output)
    destinations={'reviews_analyzed.csv':'curated/reviews/p3_v1/','sentiment_model.joblib':'curated/models/p3_v1/','model_metrics.json':'curated/analytics/p3_v1/','confusion_matrix.png':'curated/analytics/p3_v1/','product_sentiment_summary.csv':'curated/analytics/p3_v1/','test_predictions.csv':'curated/analytics/p3_v1/'}
    for name,prefix in destinations.items():
        with (output/name).open('rb') as f: container.upload_blob(prefix+name,f,overwrite=False)
        print('Uploaded:',prefix+name)
if __name__=='__main__': run()
