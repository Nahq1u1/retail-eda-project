-- =====================================================================
-- Part III - Script 04: physical extension (run after Part II scripts 01-03)
-- Adds the source-ID mapping table and the materialized summary table,
-- and lets the lake catalog register ML models and analytics files.
-- The new composite index is added later in script 07, so that script 06
-- can measure the "before" plan first.
-- =====================================================================
USE retail_eda;
SET SQL_SAFE_UPDATES = 0;

-- 1. Map external product IDs (public review data set) to our ProductIDs.
--    PK (SourceSystem, ExternalProductID): one external ID maps to one product.
--    UNIQUE (SourceSystem, ProductID): one product is not mapped twice by the same source.
DROP TABLE IF EXISTS ProductSourceMap;
CREATE TABLE ProductSourceMap (
  SourceSystem       VARCHAR(50) NOT NULL,
  ExternalProductID  VARCHAR(50) NOT NULL,
  ProductID          INT NOT NULL,
  PRIMARY KEY (SourceSystem, ExternalProductID),
  CONSTRAINT uq_psm_product UNIQUE (SourceSystem, ProductID),
  CONSTRAINT fk_psm_product FOREIGN KEY (ProductID) REFERENCES Product(ProductID)
) ENGINE=InnoDB;

-- 2. Selective materialization: a stored copy of v_product_review_summary.
--    One row per product (PK = ProductID, so InnoDB clusters rows by product).
--    Refreshed in one transaction by sp_refresh_review_summary (script 07).
DROP TABLE IF EXISTS ProductReviewSummary;
CREATE TABLE ProductReviewSummary (
  ProductID       INT PRIMARY KEY,
  ReviewCount     BIGINT NOT NULL,
  AvgRating       DECIMAL(4,2) NULL,
  PctRecommended  DECIMAL(5,2) NULL,
  AvgSentiment    DECIMAL(4,3) NULL,
  LastRefreshed   DATETIME NOT NULL,
  CONSTRAINT fk_prs_product FOREIGN KEY (ProductID) REFERENCES Product(ProductID)
) ENGINE=InnoDB;
-- secondary index for "rank products by sentiment" reports
CREATE INDEX ix_prs_sentiment ON ProductReviewSummary (AvgSentiment, ReviewCount);

-- 3. Let the lake catalog also hold ML model files and analytics outputs.
ALTER TABLE DataLakeObject DROP CHECK ck_lake_type;
ALTER TABLE DataLakeObject ADD CONSTRAINT ck_lake_type
  CHECK (ContentType IN ('review','support_chat','product_image','catalog','ml_model','analytics'));

-- Check
SELECT TABLE_NAME, TABLE_ROWS
FROM information_schema.TABLES
WHERE TABLE_SCHEMA = 'retail_eda' AND TABLE_NAME IN ('ProductSourceMap','ProductReviewSummary');
