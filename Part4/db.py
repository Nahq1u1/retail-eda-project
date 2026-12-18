"""Map the actual InnoDB schema with SQLAlchemy, once at process startup."""
import pymysql
from pymysql.constants import CLIENT
from sqlalchemy import MetaData, create_engine, inspect
from sqlalchemy.orm import registry, sessionmaker
from settings import DB, SCHEMA

engine = create_engine("mysql+pymysql://", pool_pre_ping=True, pool_recycle=1200,
                       # The ORM checks matched rows, even for updates that round to the old score.
                       creator=lambda: pymysql.connect(database=SCHEMA, client_flag=CLIENT.FOUND_ROWS, **DB))
Session = sessionmaker(bind=engine, expire_on_commit=False)
mapper = registry(metadata=MetaData())
names = """Product Customer Category Carrier PostalCode ProductVariant ProductSourceMap Inventory InventoryTransaction Store
Orders OrderItem Payment OrderAddress Shipment ShipmentItem Promotion OrderPromotion
DataLakeObject ProductReview ProductReviewSummary ModelRun ReviewEvent QualityCase Checkout""".split()
# Windows MySQL stores table names in lowercase. Match them without case.
actual = {t.lower(): t for t in inspect(engine).get_table_names()}
mapper.metadata.reflect(bind=engine, only=[actual[n.lower()] for n in names], resolve_fks=False)
for name in names:
    cls = type(name, (), {})
    mapper.map_imperatively(cls, mapper.metadata.tables[actual[name.lower()]])
    globals()[name] = cls
