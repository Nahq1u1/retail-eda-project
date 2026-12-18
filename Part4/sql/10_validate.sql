-- Read-only verification. Select your Part IV demo database first.
SELECT VERSION() AS ServerVersion;
SELECT RunID, LEFT(SourceHash,12) AS SourceHash, NewRows, FitRows, ReviewRows,
       MacroF1, NegativeRecall FROM ModelRun ORDER BY RunID;
SELECT COUNT(*) AS Mismatches FROM v_product_review_summary v
LEFT JOIN ProductReviewSummary s USING(ProductID)
WHERE s.ProductID IS NULL OR v.ReviewCount<>s.ReviewCount
   OR NOT (v.AvgRating <=> s.AvgRating AND v.AvgSentiment <=> s.AvgSentiment
           AND v.PctRecommended <=> s.PctRecommended);
SELECT COUNT(*) AS AllReviewRows, COUNT(DISTINCT ProductID) AS ProductsWithReviews
FROM ProductReview;
SELECT m.ExternalProductID,m.ProductID,s.ReviewCount,s.AvgRating,s.AvgSentiment,
       SUM(r.SentimentLabel='negative') AS PredictedNegative
FROM ProductSourceMap m JOIN ProductReviewSummary s USING(ProductID)
JOIN ProductReview r USING(ProductID)
WHERE m.SourceSystem='P2_PUBLIC_REVIEWS' AND m.ExternalProductID IN ('1055','1078','1079')
GROUP BY m.ExternalProductID,m.ProductID,s.ReviewCount,s.AvgRating,s.AvgSentiment;
SELECT e.EventKey,e.InitialLabel,e.InitialScore,r.SentimentLabel,r.SentimentScore,
       c.CaseID,c.Status,c.Reviewer FROM ReviewEvent e JOIN ProductReview r USING(ReviewID)
LEFT JOIN QualityCase c USING(ReviewID);
SELECT x.OrderID,x.RunID,x.CaseID,o.Subtotal,o.DiscountAmount,o.TaxAmount,
       o.ShippingFee,o.TotalAmount,p.Amount,p.PaymentStatus,t.QuantityChange,x.Remaining
FROM Checkout x JOIN Orders o USING(OrderID) JOIN Payment p USING(OrderID)
JOIN InventoryTransaction t ON t.ReferenceType='Order' AND t.ReferenceID=CAST(x.OrderID AS CHAR)
ORDER BY x.OrderID;
SET @pid=(SELECT ProductID FROM ProductSourceMap
          WHERE SourceSystem='P2_PUBLIC_REVIEWS' AND ExternalProductID='1078');
-- Compare the same count under the two access paths.
EXPLAIN ANALYZE SELECT COUNT(*) FROM ProductReview IGNORE INDEX (ix_review_product_sentiment)
WHERE ProductID=@pid AND SentimentLabel='negative';
EXPLAIN ANALYZE SELECT COUNT(*) FROM ProductReview
WHERE ProductID=@pid AND SentimentLabel='negative';
-- Compare full aggregation with the maintained summary.
EXPLAIN ANALYZE SELECT ReviewCount,AvgRating,AvgSentiment FROM v_product_review_summary WHERE ProductID=@pid;
EXPLAIN ANALYZE SELECT ReviewCount,AvgRating,AvgSentiment FROM ProductReviewSummary WHERE ProductID=@pid;
EXPLAIN ANALYZE SELECT QuantityOnHand FROM Inventory WHERE StoreID=2
 AND VariantID=(SELECT VariantID FROM ProductVariant WHERE SKU='ED-1055-M');

-- Top-ten ranking reads the whole population in the view, with a different access path in the table.
EXPLAIN ANALYZE SELECT ProductID, AvgSentiment FROM v_product_review_summary
WHERE ReviewCount>=20 ORDER BY AvgSentiment ASC LIMIT 10;
EXPLAIN ANALYZE SELECT ProductID, AvgSentiment FROM ProductReviewSummary
WHERE ReviewCount>=20 ORDER BY AvgSentiment ASC LIMIT 10;
