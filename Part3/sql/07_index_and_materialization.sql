-- =====================================================================
-- Part III - Script 07: new composite index + summary refresh procedure
-- =====================================================================
USE retail_eda;
SET SQL_SAFE_UPDATES = 0;

-- 1. Index for "negative reviews of a product" and "negative count per product".
--    (ProductID, SentimentLabel) lets MySQL jump straight to the negative rows of
--    one product, and makes Q2 an index-only scan. The old (ProductID, Rating)
--    index stays for rating queries.
CREATE INDEX ix_review_product_sentiment ON ProductReview (ProductID, SentimentLabel);
ANALYZE TABLE ProductReview;

-- 2. Full refresh of the materialized summary, in one transaction,
--    so readers never see a half-built table.
DROP PROCEDURE IF EXISTS sp_refresh_review_summary;
DELIMITER //
CREATE PROCEDURE sp_refresh_review_summary()
BEGIN
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;
  START TRANSACTION;
    DELETE FROM ProductReviewSummary;
    INSERT INTO ProductReviewSummary
      (ProductID, ReviewCount, AvgRating, PctRecommended, AvgSentiment, LastRefreshed)
    SELECT ProductID, ReviewCount, AvgRating, PctRecommended, AvgSentiment, NOW()
    FROM v_product_review_summary;
  COMMIT;
END //
DELIMITER ;

CALL sp_refresh_review_summary();
SELECT COUNT(*) AS SummaryRows, MAX(LastRefreshed) AS RefreshedAt FROM ProductReviewSummary;
