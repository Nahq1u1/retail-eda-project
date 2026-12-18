-- =====================================================================
-- Part III - Script 08: "after" measurements + validation
-- Same three questions as script 06, now with the new index and the summary table.
-- =====================================================================
USE retail_eda;
SET @pid = (SELECT ProductID FROM ProductSourceMap
            WHERE SourceSystem = 'P2_PUBLIC_REVIEWS' AND ExternalProductID = '1078');

-- Q1 (should now use ix_review_product_sentiment)
EXPLAIN SELECT ReviewID, Rating, SentimentScore, ReviewTitle
FROM ProductReview WHERE ProductID = @pid AND SentimentLabel = 'negative';
SELECT ReviewID, Rating, SentimentScore, ReviewTitle
FROM ProductReview WHERE ProductID = @pid AND SentimentLabel = 'negative';

-- Q2 (should show "Using index")
EXPLAIN SELECT ProductID, COUNT(*) AS NegativeReviews
FROM ProductReview WHERE SentimentLabel = 'negative' GROUP BY ProductID
ORDER BY NegativeReviews DESC LIMIT 10;
SELECT ProductID, COUNT(*) AS NegativeReviews
FROM ProductReview WHERE SentimentLabel = 'negative' GROUP BY ProductID
ORDER BY NegativeReviews DESC LIMIT 10;

-- Q3 from the materialized summary table
EXPLAIN SELECT s.ProductID, p.ProductName, s.ReviewCount, s.AvgRating, s.AvgSentiment
FROM ProductReviewSummary s JOIN Product p ON p.ProductID = s.ProductID
WHERE s.ReviewCount >= 20 ORDER BY s.AvgSentiment LIMIT 10;
SELECT s.ProductID, p.ProductName, s.ReviewCount, s.AvgRating, s.AvgSentiment
FROM ProductReviewSummary s JOIN Product p ON p.ProductID = s.ProductID
WHERE s.ReviewCount >= 20 ORDER BY s.AvgSentiment LIMIT 10;

-- V1: summary table must match the view exactly (expect 0)
SELECT COUNT(*) AS MismatchRows
FROM v_product_review_summary v
LEFT JOIN ProductReviewSummary s ON s.ProductID = v.ProductID
WHERE s.ProductID IS NULL
   OR s.ReviewCount <> v.ReviewCount
   OR NOT (s.AvgSentiment <=> v.AvgSentiment)
   OR NOT (s.AvgRating <=> v.AvgRating);

-- V2: row and product counts of the loaded predictions (expect 22641 and 1179)
SELECT COUNT(*) AS LoadedReviews, COUNT(DISTINCT r.ProductID) AS LoadedProducts
FROM ProductReview r JOIN DataLakeObject o ON o.ObjectID = r.ObjectID
WHERE o.ObjectPath = 'curated/reviews/p3_v1/reviews_analyzed.csv';

-- V3: sentiment label distribution stored in the database
SELECT SentimentLabel, COUNT(*) AS Reviews
FROM ProductReview r JOIN DataLakeObject o ON o.ObjectID = r.ObjectID
WHERE o.ObjectPath = 'curated/reviews/p3_v1/reviews_analyzed.csv'
GROUP BY SentimentLabel;

-- V4: P3 files registered in the lake catalog
SELECT ObjectID, ZoneName, ContentType, ObjectPath, RecordCount
FROM DataLakeObject WHERE ObjectPath LIKE 'curated/%/p3_v1/%' ORDER BY ObjectID;

-- V5: physical size of the review table and its indexes
SELECT TABLE_NAME, ROUND(DATA_LENGTH/1024) AS DataKB, ROUND(INDEX_LENGTH/1024) AS IndexKB
FROM information_schema.TABLES
WHERE TABLE_SCHEMA = 'retail_eda'
  AND TABLE_NAME IN ('ProductReview','ProductReviewSummary','ProductSourceMap');
