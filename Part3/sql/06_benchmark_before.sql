-- =====================================================================
-- Part III - Script 06: "before" measurements
-- Run after script 05 (data loaded) and BEFORE script 07 (new index + summary).
-- Q1: negative reviews of one product (clothing 1078, the product with most reviews)
-- Q2: negative review count per product
-- Q3: top 10 lowest-sentiment products with at least 20 reviews, from the VIEW
-- Look at the "key", "rows" and "Extra" columns of each EXPLAIN,
-- and at the Duration column in the Output panel.
-- =====================================================================
USE retail_eda;
ANALYZE TABLE ProductReview;
SET @pid = (SELECT ProductID FROM ProductSourceMap
            WHERE SourceSystem = 'P2_PUBLIC_REVIEWS' AND ExternalProductID = '1078');

-- Q1
EXPLAIN SELECT ReviewID, Rating, SentimentScore, ReviewTitle
FROM ProductReview WHERE ProductID = @pid AND SentimentLabel = 'negative';
SELECT ReviewID, Rating, SentimentScore, ReviewTitle
FROM ProductReview WHERE ProductID = @pid AND SentimentLabel = 'negative';

-- Q2
EXPLAIN SELECT ProductID, COUNT(*) AS NegativeReviews
FROM ProductReview WHERE SentimentLabel = 'negative' GROUP BY ProductID
ORDER BY NegativeReviews DESC LIMIT 10;
SELECT ProductID, COUNT(*) AS NegativeReviews
FROM ProductReview WHERE SentimentLabel = 'negative' GROUP BY ProductID
ORDER BY NegativeReviews DESC LIMIT 10;

-- Q3 (computed on the fly from all reviews through the view)
EXPLAIN SELECT ProductID, ProductName, ReviewCount, AvgRating, AvgSentiment
FROM v_product_review_summary WHERE ReviewCount >= 20
ORDER BY AvgSentiment LIMIT 10;
SELECT ProductID, ProductName, ReviewCount, AvgRating, AvgSentiment
FROM v_product_review_summary WHERE ReviewCount >= 20
ORDER BY AvgSentiment LIMIT 10;
