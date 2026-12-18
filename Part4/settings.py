"""Configuration for the local course demo. No production credentials."""
import os
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent
P3 = ROOT.parent / "Part3"
SCHEMA = os.getenv("DB_NAME", "retail_p4_demo")
if not re.fullmatch(r"retail_p4_[a-z0-9_]{1,40}", SCHEMA):
    raise ValueError("Use a separate schema named retail_p4_<suffix>.")
LAKE = Path(os.getenv("P4_LAKE", ROOT / "state" / SCHEMA)).resolve()
INBOX = LAKE / "raw" / "reviews"
DB = dict(user=os.getenv("DB_USER","root"), password=os.getenv("DB_PASSWORD",""),
          host=os.getenv("DB_HOST","127.0.0.1"), port=int(os.getenv("DB_PORT","3306")),
          charset="utf8mb4", unix_socket=os.getenv("DB_SOCKET") or None)
ITEMS = {"1055": "Wide-leg culottes", "1079": "Belted dress", "1078": "Day dress"}
SOURCE = "P2_PUBLIC_REVIEWS"
BASE_CSV = P3 / "results" / "reviews_analyzed.csv"
BASE_MODEL = P3 / "results" / "sentiment_model.joblib"
BASE_HASH = "bd0ed89b6cc561ffd304bdcf7444d93f58290a203920b082be1a5f02caa1f58d"
MODEL_HASH = "4fb3581f452e71c5e962d2df765bd3b62085855d402c5821d7c70e1e50651f27"
