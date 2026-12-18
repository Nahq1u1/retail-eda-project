"""One-time bootstrap. Reuse P2/P3 SQL inside a new, explicitly named database."""
import hashlib
import re
import pymysql
from pymysql.constants import CLIENT
from settings import DB, SCHEMA, P3, ROOT, INBOX, BASE_CSV, BASE_MODEL, BASE_HASH, MODEL_HASH


def statements(path):
    # Only for these versioned course scripts. DELIMITER is a mysql client directive.
    sql = path.read_text(encoding="utf8")
    sql = re.sub(r"(?im)^(DROP DATABASE IF EXISTS|CREATE DATABASE|USE) retail_eda[^;]*;", "", sql)
    sql = sql.replace("'retail_eda'", "'" + SCHEMA + "'")
    if re.search(r"(?im)^\s*(DROP DATABASE|CREATE DATABASE|USE\s)",sql):
        raise ValueError("Unexpected schema switch")
    if "DELIMITER //" in sql:
        before, tail = sql.split("DELIMITER //")
        procedure, after = tail.split("DELIMITER ;")
        return before, procedure.strip().removesuffix("//"), after
    return (sql,)


def initialize():
    for p, expected in ((BASE_CSV, BASE_HASH), (BASE_MODEL, MODEL_HASH)):
        if hashlib.sha256(p.read_bytes()).hexdigest() != expected:
            raise ValueError(f"Restore the original binary or CSV bytes for {p.name}")
    if any(INBOX.glob("*.json")):
        raise ValueError("Use a clean P4_LAKE with a new demo schema.")
    with pymysql.connect(**DB, autocommit=True,client_flag=CLIENT.MULTI_STATEMENTS) as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT COUNT(*) FROM information_schema.SCHEMATA WHERE SCHEMA_NAME=%s",(SCHEMA,))
            if cur.fetchone()[0]:
                raise SystemExit(f"{SCHEMA} already exists. Reuse it or select a new DB_NAME.")
            cur.execute(f"CREATE DATABASE `{SCHEMA}` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci")
            conn.select_db(SCHEMA)
            for path in [*sorted((P3/"sql").glob("0[1-8]_*.sql")),ROOT/"sql/09_retail_workflow.sql"]:
                print("Applying",path.name,flush=True)
                for block in statements(path):
                    cur.execute(block)
                    while cur.nextset():
                        pass
            cur.execute("""SELECT COUNT(*),COUNT(DISTINCT ProductID)
                           FROM ProductReview JOIN ModelRun ON SnapshotID=ObjectID WHERE RunID=1""")
            counts=cur.fetchone()
            if counts!=(22641,1179):
                raise RuntimeError(counts)
            cur.execute("SELECT COUNT(*) FROM Inventory JOIN ProductVariant USING(VariantID) WHERE SKU LIKE 'ED-%'")
            if cur.fetchone()[0]!=6:
                raise RuntimeError("Check the demo inventory.")
            print(SCHEMA, "ready.",counts,"scored reviews and mapped products")
    INBOX.mkdir(parents=True, exist_ok=True)


if __name__=="__main__":
    initialize()
