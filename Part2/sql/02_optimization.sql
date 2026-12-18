-- =====================================================================
-- Part II, Step 2: optimization of the logical schema
-- Run after 01_logical_schema.sql. Each step says what changes and why.
-- =====================================================================
USE retail_eda;

-- ---------------------------------------------------------------------
-- STEP 1 (3NF): Zip code decides city and state.
-- City and State depend on Zip, not on the address key, so they were stored
-- again and again. We move them to a PostalCode table. OrderAddress is NOT
-- changed on purpose: it is a snapshot of what the customer typed at checkout.
-- ---------------------------------------------------------------------
CREATE TABLE PostalCode (
  Zip    VARCHAR(10) PRIMARY KEY,
  City   VARCHAR(50) NOT NULL,
  State  VARCHAR(30) NOT NULL
) ENGINE=InnoDB;

INSERT IGNORE INTO PostalCode (Zip, City, State)
  SELECT Zip, City, State FROM CustomerAddress WHERE Zip IS NOT NULL AND City IS NOT NULL AND State IS NOT NULL;
INSERT IGNORE INTO PostalCode (Zip, City, State)
  SELECT Zip, City, State FROM Store WHERE Zip IS NOT NULL AND City IS NOT NULL AND State IS NOT NULL;

ALTER TABLE CustomerAddress
  DROP COLUMN City, DROP COLUMN State,
  MODIFY Zip VARCHAR(10) NOT NULL,
  ADD CONSTRAINT fk_custaddr_zip FOREIGN KEY (Zip) REFERENCES PostalCode(Zip);

ALTER TABLE Store
  DROP COLUMN City, DROP COLUMN State,
  ADD CONSTRAINT fk_store_zip FOREIGN KEY (Zip) REFERENCES PostalCode(Zip);

-- ---------------------------------------------------------------------
-- STEP 2 (1NF): three legacy ID columns on Customer are a repeating group.
-- A fourth source system would need a new column. We use one row per
-- (source system, legacy ID), and the pair must be unique so the ETL
-- cannot map one old ID to two customers.
-- ---------------------------------------------------------------------
CREATE TABLE CustomerLegacyID (
  CustomerID    INT NOT NULL,
  SourceSystem  VARCHAR(20) NOT NULL,
  LegacyID      VARCHAR(30) NOT NULL,
  PRIMARY KEY (SourceSystem, LegacyID),
  CONSTRAINT fk_legacy_customer FOREIGN KEY (CustomerID) REFERENCES Customer(CustomerID),
  CONSTRAINT ck_legacy_source CHECK (SourceSystem IN ('Online','POS','Loyalty'))
) ENGINE=InnoDB;

INSERT INTO CustomerLegacyID SELECT CustomerID,'Online', LegacyOnlineID FROM Customer WHERE LegacyOnlineID IS NOT NULL;
INSERT INTO CustomerLegacyID SELECT CustomerID,'POS',    LegacyPOSID    FROM Customer WHERE LegacyPOSID    IS NOT NULL;
INSERT INTO CustomerLegacyID SELECT CustomerID,'Loyalty',LegacyMemberID FROM Customer WHERE LegacyMemberID IS NOT NULL;

ALTER TABLE Customer DROP COLUMN LegacyOnlineID, DROP COLUMN LegacyPOSID, DROP COLUMN LegacyMemberID;

-- ---------------------------------------------------------------------
-- STEP 3: anonymous in-store sales.
-- Many store customers do not give any information. Orders.CustomerID must
-- be allowed to be empty, otherwise these sales cannot be stored at all.
-- ---------------------------------------------------------------------
ALTER TABLE Orders MODIFY CustomerID INT NULL;

-- ---------------------------------------------------------------------
-- STEP 4: derived column. TotalAmount is always
-- Subtotal - DiscountAmount + TaxAmount + ShippingFee. A stored generated
-- column keeps it fast to read and impossible to get out of sync.
-- ---------------------------------------------------------------------
ALTER TABLE Orders DROP COLUMN TotalAmount;
ALTER TABLE Orders ADD COLUMN TotalAmount DECIMAL(10,2)
  AS (Subtotal - DiscountAmount + TaxAmount + ShippingFee) STORED;

-- ---------------------------------------------------------------------
-- STEP 5: domain and sanity constraints, so bad data is stopped by the
-- database and not only by application code.
-- ---------------------------------------------------------------------
ALTER TABLE CustomerAddress  ADD CONSTRAINT ck_custaddr_type  CHECK (AddressType IN ('Home','Billing','Shipping'));
ALTER TABLE MembershipAccount ADD CONSTRAINT ck_member_points CHECK (PointsBalance >= 0);
ALTER TABLE MembershipAccount ADD CONSTRAINT ck_member_dates  CHECK (EndDate IS NULL OR EndDate >= StartDate);
ALTER TABLE Product          ADD CONSTRAINT ck_product_status CHECK (Status IN ('Active','Discontinued'));
ALTER TABLE Product          ADD CONSTRAINT ck_product_price  CHECK (UnitPrice >= 0);
ALTER TABLE ProductVariant   ADD CONSTRAINT ck_variant_price  CHECK (PriceOverride IS NULL OR PriceOverride >= 0);
ALTER TABLE Store            ADD CONSTRAINT ck_store_type     CHECK (StoreType IN ('Online','Retail','Warehouse'));
ALTER TABLE Inventory        ADD CONSTRAINT ck_inv_qty        CHECK (QuantityOnHand >= 0);
ALTER TABLE InventoryTransaction ADD CONSTRAINT ck_invtx_type CHECK (TransactionType IN ('Sale','Restock','Return','Adjustment','Transfer'));
ALTER TABLE Orders           ADD CONSTRAINT ck_orders_channel CHECK (Channel IN ('Online','In-store'));
ALTER TABLE Orders           ADD CONSTRAINT ck_orders_status  CHECK (OrderStatus IN ('New','Paid','Shipped','Completed','Cancelled'));
ALTER TABLE Orders           ADD CONSTRAINT ck_orders_money   CHECK (Subtotal >= 0 AND DiscountAmount >= 0 AND TaxAmount >= 0 AND ShippingFee >= 0);
ALTER TABLE OrderAddress     ADD CONSTRAINT ck_orderaddr_type CHECK (AddressType IN ('Shipping','Billing'));
ALTER TABLE OrderItem        ADD CONSTRAINT ck_orderitem_qty  CHECK (Quantity > 0 AND UnitPrice >= 0);
ALTER TABLE Promotion        ADD CONSTRAINT ck_promo_type     CHECK (DiscountType IN ('Percentage','Fixed'));
ALTER TABLE Promotion        ADD CONSTRAINT ck_promo_status   CHECK (Status IN ('Active','Paused','Expired'));
ALTER TABLE Promotion        ADD CONSTRAINT ck_promo_dates    CHECK (EndDate IS NULL OR EndDate >= StartDate);
ALTER TABLE Payment          ADD CONSTRAINT ck_payment_status CHECK (PaymentStatus IN ('Paid','Failed','Refunded'));
ALTER TABLE Shipment         ADD CONSTRAINT ck_ship_status    CHECK (ShipmentStatus IN ('Packed','In transit','Delivered'));
ALTER TABLE ShipmentItem     ADD CONSTRAINT ck_shipitem_qty   CHECK (ShippedQuantity > 0);
ALTER TABLE ReturnRequest    ADD CONSTRAINT ck_return_status  CHECK (ReturnStatus IN ('Requested','Approved','Received','Refunded','Rejected'));
ALTER TABLE ReturnItem       ADD CONSTRAINT ck_retitem_qty    CHECK (ReturnQuantity > 0);
ALTER TABLE SupportTicket    ADD CONSTRAINT ck_ticket_status  CHECK (TicketStatus IN ('Open','In progress','Closed'));
ALTER TABLE SupportTicket    ADD CONSTRAINT ck_ticket_dates   CHECK (CloseDate IS NULL OR CloseDate >= OpenDate);

-- ---------------------------------------------------------------------
-- STEP 6: indexes for the queries the business cases need.
-- InnoDB already indexes every foreign key column that is the first column
-- of a key, so we only add what is missing.
-- ---------------------------------------------------------------------
CREATE UNIQUE INDEX ix_customer_email       ON Customer (Email);                        -- login / matching, NULLs allowed
CREATE INDEX ix_orders_date                 ON Orders (OrderDate);                      -- sales by period
CREATE INDEX ix_orders_store_date           ON Orders (StoreID, OrderDate);             -- store reports
CREATE INDEX ix_orders_customer_date        ON Orders (CustomerID, OrderDate);          -- customer history
CREATE INDEX ix_orderitem_variant           ON OrderItem (VariantID);                   -- what sold per SKU
CREATE INDEX ix_inventory_variant           ON Inventory (VariantID);                   -- stock of one SKU in all stores
CREATE INDEX ix_invtx_inventory_date        ON InventoryTransaction (StoreID, VariantID, TransactionDate);
CREATE INDEX ix_shipment_tracking           ON Shipment (TrackingNumber);               -- tracking look-up
CREATE INDEX ix_ticket_open_date            ON SupportTicket (OpenDate);

-- ---------------------------------------------------------------------
-- STEP 7: extension for unstructured data (hybrid model).
-- The files stay in the data lake (Azure Data Lake Storage Gen2). The database
-- keeps a catalog row for each lake file plus small structured facts about
-- each record, so SQL can join structured and unstructured data.
-- ---------------------------------------------------------------------
CREATE TABLE DataLakeObject (
  ObjectID       INT AUTO_INCREMENT PRIMARY KEY,
  StorageAccount VARCHAR(63)  NOT NULL,
  ContainerName  VARCHAR(63)  NOT NULL,
  ObjectPath     VARCHAR(400) NOT NULL,          -- path inside the container
  ZoneName       VARCHAR(10)  NOT NULL,          -- raw or curated
  ContentType    VARCHAR(20)  NOT NULL,          -- review, support_chat, product_image, catalog
  FileFormat     VARCHAR(10)  NOT NULL,          -- csv, jpg, json ...
  SourceName     VARCHAR(100),
  RecordCount    INT NULL,                       -- rows in the file, if it is a table-like file
  FileSizeBytes  BIGINT NULL,
  IngestedAt     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT uq_lake_path UNIQUE (StorageAccount, ContainerName, ObjectPath),
  CONSTRAINT ck_lake_zone CHECK (ZoneName IN ('raw','curated')),
  CONSTRAINT ck_lake_type CHECK (ContentType IN ('review','support_chat','product_image','catalog'))
) ENGINE=InnoDB;

CREATE TABLE ProductReview (
  ReviewID             INT AUTO_INCREMENT PRIMARY KEY,
  ProductID            INT NOT NULL,
  CustomerID           INT NULL,                  -- reviews in the public data set are anonymous
  Rating               TINYINT NOT NULL,
  IsRecommended        BOOLEAN,
  PositiveFeedbackCnt  INT NOT NULL DEFAULT 0,
  ReviewTitle          VARCHAR(255),
  ObjectID             INT NOT NULL,              -- lake file that holds the full review text
  SourceRowNumber      INT NOT NULL,              -- row of the review inside that file
  SentimentScore       DECIMAL(4,3) NULL,         -- filled later by text analytics (-1 to 1)
  SentimentLabel       VARCHAR(10) NULL,
  CONSTRAINT ck_review_rating CHECK (Rating BETWEEN 1 AND 5),
  CONSTRAINT ck_review_sentiment CHECK (SentimentScore IS NULL OR SentimentScore BETWEEN -1 AND 1),
  CONSTRAINT uq_review_source UNIQUE (ObjectID, SourceRowNumber),
  CONSTRAINT fk_review_product  FOREIGN KEY (ProductID)  REFERENCES Product(ProductID),
  CONSTRAINT fk_review_customer FOREIGN KEY (CustomerID) REFERENCES Customer(CustomerID),
  CONSTRAINT fk_review_object   FOREIGN KEY (ObjectID)   REFERENCES DataLakeObject(ObjectID)
) ENGINE=InnoDB;
CREATE INDEX ix_review_product ON ProductReview (ProductID, Rating);

CREATE TABLE SupportInteraction (
  InteractionID    INT AUTO_INCREMENT PRIMARY KEY,
  TicketID         INT NULL,                      -- NULL until the chat is matched to a ticket
  ObjectID         INT NOT NULL,                  -- lake file that holds the conversation text
  SourceRowNumber  INT NOT NULL,
  IntentCategory   VARCHAR(50),
  Intent           VARCHAR(80),
  CONSTRAINT uq_interaction_source UNIQUE (ObjectID, SourceRowNumber),
  CONSTRAINT fk_interaction_ticket FOREIGN KEY (TicketID) REFERENCES SupportTicket(TicketID),
  CONSTRAINT fk_interaction_object FOREIGN KEY (ObjectID) REFERENCES DataLakeObject(ObjectID)
) ENGINE=InnoDB;
CREATE INDEX ix_interaction_ticket ON SupportInteraction (TicketID);
CREATE INDEX ix_interaction_intent ON SupportInteraction (IntentCategory, Intent);

CREATE TABLE ProductImage (
  ImageID     INT AUTO_INCREMENT PRIMARY KEY,
  ProductID   INT NOT NULL,
  VariantID   INT NULL,                           -- set when the picture shows one color/size only
  ObjectID    INT NOT NULL,                       -- the image file in the lake
  IsPrimary   BOOLEAN NOT NULL DEFAULT FALSE,
  CONSTRAINT uq_image_object UNIQUE (ObjectID),
  CONSTRAINT fk_image_product FOREIGN KEY (ProductID) REFERENCES Product(ProductID),
  CONSTRAINT fk_image_variant FOREIGN KEY (VariantID) REFERENCES ProductVariant(VariantID),
  CONSTRAINT fk_image_object  FOREIGN KEY (ObjectID)  REFERENCES DataLakeObject(ObjectID)
) ENGINE=InnoDB;

-- A view that lets an analyst read one summary per product. It is the place
-- where the insight from unstructured text feeds back into the EDA.
CREATE VIEW v_product_review_summary AS
SELECT p.ProductID, p.ProductName,
       COUNT(r.ReviewID)                        AS ReviewCount,
       ROUND(AVG(r.Rating), 2)                  AS AvgRating,
       ROUND(AVG(r.IsRecommended) * 100, 1)     AS PctRecommended,
       ROUND(AVG(r.SentimentScore), 3)          AS AvgSentiment
FROM Product p
LEFT JOIN ProductReview r ON r.ProductID = p.ProductID
GROUP BY p.ProductID, p.ProductName;
