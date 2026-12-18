-- =====================================================================
-- Part II, Step 3: small sample data and test queries.
-- Run after 01 and 02. The rows are made up for the demo, except the
-- DataLakeObject paths, which point to the files we uploaded to Azure.
-- If your uploaded file names are different, change them in section D.
-- =====================================================================
USE retail_eda;

-- A. master data -------------------------------------------------------
INSERT INTO PostalCode VALUES ('10003','New York','NY'),('07030','Hoboken','NJ'),('11201','Brooklyn','NY');
INSERT INTO Category (CategoryID, CategoryName, ParentCategoryID) VALUES (1,'Women',NULL),(2,'Dresses',1),(3,'Tops',1);
INSERT INTO Product (ProductID, ProductName, CategoryID, Brand, UnitPrice, Status) VALUES
 (1077,'Floral Midi Dress',2,'Retailer',89.00,'Active'),
 (1049,'Cotton Jumpsuit',2,'Retailer',74.50,'Active'),
 (850 ,'Silk Blouse',3,'Retailer',59.00,'Active');
INSERT INTO ProductVariant (VariantID, ProductID, SKU, Color, Size, PriceOverride) VALUES
 (1,1077,'DR-1077-BLU-S','Blue','S',NULL),(2,1077,'DR-1077-BLU-M','Blue','M',NULL),
 (3,1049,'JS-1049-BLK-M','Black','M',79.00),(4,850,'TP-0850-WHT-S','White','S',NULL);
INSERT INTO Store (StoreID, StoreName, StoreType, Street, Zip) VALUES
 (1,'Web Store','Online',NULL,NULL),(2,'Union Square Store','Retail','10 Union Sq W','10003'),(3,'Main Warehouse','Warehouse','1 Dock St','07030');
INSERT INTO Inventory VALUES (2,1,5,10),(2,3,40,10),(3,1,200,50),(3,2,150,50),(3,3,90,50),(3,4,120,50);
INSERT INTO Carrier (CarrierID, CarrierName, Phone) VALUES (1,'UPS','800-742-5877');
INSERT INTO Promotion (PromotionID, PromoCode, PromotionName, DiscountType, DiscountValue, StartDate, EndDate, Status)
 VALUES (1,'FALL10','Fall 10 percent','Percentage',10,'2026-09-01','2026-12-01','Active');

-- B. customers and orders ----------------------------------------------
INSERT INTO Customer (CustomerID, FirstName, LastName, Email, Phone, DOB, JoinDate) VALUES
 (1,'Ann','Lee','ann.lee@example.com','212-555-0101','1990-04-02','2025-01-15');
INSERT INTO CustomerLegacyID VALUES (1,'Online','W-1001'),(1,'POS','P-2001'),(1,'Loyalty','M-3001');
INSERT INTO CustomerAddress (CustomerID, AddressType, Street, Zip) VALUES (1,'Home','55 Bank St','10003');
INSERT INTO MembershipAccount (CustomerID, Tier, PointsBalance, StartDate) VALUES (1,'Gold',450,'2025-02-01');

-- online order with a coupon, shipped in two packages
INSERT INTO Orders (OrderID, CustomerID, StoreID, Channel, OrderDate, OrderStatus, Subtotal, DiscountAmount, TaxAmount, ShippingFee)
 VALUES (1,1,1,'Online','2026-10-05 10:00:00','Shipped',178.00,17.80,14.20,8.00);
INSERT INTO OrderAddress (OrderID, AddressType, RecipientName, Street, Zip) VALUES (1,'Shipping','Ann Lee','55 Bank St','10003')
  ON DUPLICATE KEY UPDATE OrderID=OrderID;
INSERT INTO OrderItem VALUES (1,1,1,1,89.00),(1,2,2,1,89.00);
INSERT INTO OrderPromotion VALUES (1,1,17.80);
INSERT INTO Payment (OrderID, PaymentMethod, Amount, PaymentDate, PaymentStatus) VALUES (1,'Card',182.40,'2026-10-05 10:01:00','Paid');
INSERT INTO Shipment (ShipmentID, OrderID, CarrierID, TrackingNumber, ShipDate, ShipmentStatus) VALUES (1,1,1,'1Z999AA10123456784','2026-10-06','Delivered'),(2,1,1,'1Z999AA10123456785','2026-10-08','Delivered');
INSERT INTO ShipmentItem VALUES (1,1,1,1),(2,1,2,1);

-- return of one item in a store (buy online, return in store)
INSERT INTO ReturnRequest (ReturnID, OrderID, StoreID, ReturnDate, ReturnStatus, RefundAmount) VALUES (1,1,2,'2026-10-20','Refunded',80.10);
INSERT INTO ReturnItem VALUES (1,1,2,1,'Too small',80.10);

-- anonymous in-store sale: no customer at all
INSERT INTO Orders (OrderID, CustomerID, StoreID, Channel, OrderDate, OrderStatus, Subtotal, TaxAmount)
 VALUES (2,NULL,2,'In-store','2026-10-07 15:30:00','Completed',79.00,7.00);
INSERT INTO OrderItem VALUES (2,1,3,1,79.00);

-- ticket not about an order, and ticket about an order
INSERT INTO SupportTicket (TicketID, CustomerID, OrderID, IssueType, OpenDate, TicketStatus) VALUES
 (1,1,1,'Delivery','2026-10-09 09:00:00','Closed'),(2,1,NULL,'Product','2026-10-21 11:00:00','Open');

-- C. stock movement ----------------------------------------------------
INSERT INTO InventoryTransaction (StoreID, VariantID, TransactionType, QuantityChange, TransactionDate, ReferenceType, ReferenceID)
 VALUES (3,1,'Sale',-1,'2026-10-06 08:00:00','Order','1'),(2,1,'Return',1,'2026-10-20 12:00:00','Return','1');

-- D. data lake catalog and unstructured-data links ----------------------
INSERT INTO DataLakeObject (ObjectID, StorageAccount, ContainerName, ObjectPath, ZoneName, ContentType, FileFormat, SourceName, RecordCount) VALUES
 (1,'retaileda2026','retail-lake','raw/reviews/Womens Clothing E-Commerce Reviews.csv','raw','review','csv','Kaggle: Womens E-Commerce Clothing Reviews',23486),
 (2,'retaileda2026','retail-lake','curated/reviews/reviews_clean.csv','curated','review','csv','Cleaned copy of the review file',NULL),
 (3,'retaileda2026','retail-lake','raw/support_chats/Bitext_Sample_Customer_Support_Training_Dataset_27K_responses-v11.csv','raw','support_chat','csv','Hugging Face: Bitext customer support',NULL),
 (4,'retaileda2026','retail-lake','raw/product_images/styles.csv','raw','catalog','csv','Kaggle: Fashion Product Images (Small)',NULL),
 (5,'retaileda2026','retail-lake','raw/product_images/15970.jpg','raw','product_image','jpg','Kaggle: Fashion Product Images (Small)',NULL);

INSERT INTO ProductReview (ProductID, CustomerID, Rating, IsRecommended, PositiveFeedbackCnt, ReviewTitle, ObjectID, SourceRowNumber, SentimentScore, SentimentLabel) VALUES
 (1077,NULL,5,TRUE ,3,'Love it',      2,1, 0.910,'positive'),
 (1077,NULL,2,FALSE,0,'Runs small',   2,2,-0.420,'negative'),
 (1049,NULL,4,TRUE ,1,'Comfortable',  2,3, 0.600,'positive');
INSERT INTO SupportInteraction (TicketID, ObjectID, SourceRowNumber, IntentCategory, Intent) VALUES
 (1,3,10,'SHIPPING','delivery_options'),(2,3,57,'ORDER','track_order'),(NULL,3,58,'REFUND','check_refund_policy');
INSERT INTO ProductImage (ProductID, VariantID, ObjectID, IsPrimary) VALUES (1077,NULL,5,TRUE);

-- ======================= TEST QUERIES ==================================
-- T1: derived total. Expect order 1 = 178.00 - 17.80 + 14.20 + 8.00 = 182.40
SELECT OrderID, Subtotal, DiscountAmount, TaxAmount, ShippingFee, TotalAmount FROM Orders;

-- T2: anonymous in-store sale is stored (CustomerID is NULL)
SELECT OrderID, Channel, CustomerID FROM Orders WHERE CustomerID IS NULL;

-- T3: one customer, all legacy IDs and all channels (business case 1)
SELECT c.CustomerID, c.FirstName, l.SourceSystem, l.LegacyID
FROM Customer c JOIN CustomerLegacyID l ON l.CustomerID = c.CustomerID;

-- T4: stock of one SKU in every store, with reorder alert (business case 4)
SELECT s.StoreName, v.SKU, i.QuantityOnHand, i.ReorderLevel,
       CASE WHEN i.QuantityOnHand < i.ReorderLevel THEN 'REORDER' ELSE 'ok' END AS Alert
FROM Inventory i JOIN Store s ON s.StoreID = i.StoreID
JOIN ProductVariant v ON v.VariantID = i.VariantID WHERE v.SKU = 'DR-1077-BLU-S';

-- T5: one order shipped in two packages (business case 6)
SELECT sh.ShipmentID, sh.TrackingNumber, si.LineNumber, si.ShippedQuantity
FROM Shipment sh JOIN ShipmentItem si ON si.ShipmentID = sh.ShipmentID WHERE sh.OrderID = 1;

-- T6: hybrid query - structured product data + review facts + lake file location
SELECT p.ProductName, r.Rating, r.SentimentLabel, r.ReviewTitle,
       CONCAT('abfss://', o.ContainerName, '@', o.StorageAccount, '.dfs.core.windows.net/', o.ObjectPath) AS FullTextLocation
FROM ProductReview r JOIN Product p ON p.ProductID = r.ProductID
JOIN DataLakeObject o ON o.ObjectID = r.ObjectID ORDER BY p.ProductID, r.Rating DESC;

-- T7: support chats by ticket and intent, with the issue type from the ticket
SELECT t.TicketID, t.IssueType, si.IntentCategory, si.Intent
FROM SupportInteraction si LEFT JOIN SupportTicket t ON t.TicketID = si.TicketID;

-- T8: insight view that feeds reports (average rating, sentiment per product)
SELECT * FROM v_product_review_summary ORDER BY ProductID;

-- T9: return refunds by reason, joined back to products (return reason vs reviews)
SELECT p.ProductName, ri.Reason, ri.ReturnQuantity, ri.RefundAmount
FROM ReturnItem ri JOIN OrderItem oi ON oi.OrderID = ri.OrderID AND oi.LineNumber = ri.LineNumber
JOIN ProductVariant v ON v.VariantID = oi.VariantID JOIN Product p ON p.ProductID = v.ProductID;

-- T10: constraints really work - each statement below SHOULD FAIL
-- INSERT INTO OrderItem VALUES (1,3,1,0,10.00);                       -- quantity must be > 0
-- INSERT INTO Orders (CustomerID,StoreID,Channel,OrderDate,OrderStatus) VALUES (1,1,'Phone','2026-10-01','New'); -- bad channel
-- INSERT INTO ShipmentItem VALUES (2,2,1,1);                          -- order of shipment and order line must match
-- INSERT INTO ProductReview (ProductID,Rating,ObjectID,SourceRowNumber) VALUES (1077,6,2,99); -- rating 1..5
