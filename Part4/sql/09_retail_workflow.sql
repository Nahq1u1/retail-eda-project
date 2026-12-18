-- Part IV. Run once in a fresh copy of the Part III database.
-- Reviewed products receive fictional retail SKUs so a quote uses the correct source keys.
CREATE TABLE ModelRun (
  RunID INT AUTO_INCREMENT PRIMARY KEY,
  SourceHash CHAR(64) NOT NULL UNIQUE,
  ModelHash CHAR(64) NOT NULL,
  ModelObjectID INT NOT NULL,
  SnapshotID INT NOT NULL,
  ReviewRows INT NOT NULL,
  NewRows INT NOT NULL,
  FitRows INT NOT NULL,
  MacroF1 DECIMAL(7,6) NOT NULL,
  NegativeRecall DECIMAL(7,6) NOT NULL,
  RanAt DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (ModelObjectID) REFERENCES DataLakeObject(ObjectID),
  FOREIGN KEY (SnapshotID) REFERENCES DataLakeObject(ObjectID)
) ENGINE=InnoDB;
CREATE TABLE ReviewEvent (
  EventKey VARCHAR(48) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY,
  BodyHash CHAR(64) NOT NULL,
  ReviewID INT NOT NULL UNIQUE,
  FirstRun INT NOT NULL,
  InitialLabel VARCHAR(10) NOT NULL,
  InitialScore DECIMAL(4,3) NOT NULL,
  FOREIGN KEY (ReviewID) REFERENCES ProductReview(ReviewID),
  FOREIGN KEY (FirstRun) REFERENCES ModelRun(RunID)
) ENGINE=InnoDB;
CREATE TABLE QualityCase (
  CaseID INT AUTO_INCREMENT PRIMARY KEY,
  ReviewID INT NOT NULL UNIQUE,
  OpenedRun INT NOT NULL,
  Status VARCHAR(12) NOT NULL DEFAULT 'Open',
  Advice VARCHAR(220),
  Reviewer VARCHAR(60),
  ReviewedAt DATETIME,
  FOREIGN KEY (ReviewID) REFERENCES ProductReview(ReviewID),
  FOREIGN KEY (OpenedRun) REFERENCES ModelRun(RunID),
  CHECK (Status IN ('Open','Published','Dismissed')),
  CHECK ((Status='Published' AND Advice IS NOT NULL) OR
         (Status<>'Published' AND Advice IS NULL)),
  INDEX ix_case_queue (Status,CaseID)
) ENGINE=InnoDB;
CREATE TABLE Checkout (
  RequestID CHAR(32) PRIMARY KEY,
  OrderID INT NOT NULL UNIQUE,
  RunID INT NOT NULL,
  CaseID INT NULL,
  Remaining INT NOT NULL,
  FOREIGN KEY (OrderID) REFERENCES Orders(OrderID),
  FOREIGN KEY (RunID) REFERENCES ModelRun(RunID),
  FOREIGN KEY (CaseID) REFERENCES QualityCase(CaseID),
  CHECK (Remaining >= 0)
) ENGINE=InnoDB;

INSERT INTO ModelRun
 (SourceHash,ModelHash,ModelObjectID,SnapshotID,ReviewRows,NewRows,FitRows,MacroF1,NegativeRecall)
SELECT 'bd0ed89b6cc561ffd304bdcf7444d93f58290a203920b082be1a5f02caa1f58d',
 '4fb3581f452e71c5e962d2df765bd3b62085855d402c5821d7c70e1e50651f27',
 m.ObjectID, r.ObjectID,22641,0,18112,0.640819,0.632911
FROM DataLakeObject m CROSS JOIN DataLakeObject r
WHERE m.ObjectPath='curated/models/p3_v1/sentiment_model.joblib'
 AND r.ObjectPath='curated/reviews/p3_v1/reviews_analyzed.csv'
 AND m.StorageAccount='retaileda2026' AND r.StorageAccount='retaileda2026';

-- Demo merchandise only. Never match a public Clothing ID to ProductID directly.
INSERT INTO ProductVariant(ProductID,SKU,Color,Size,PriceOverride)
SELECT ProductID, CONCAT('ED-',ExternalProductID,'-M'),
 CASE ExternalProductID WHEN '1055' THEN 'Slate' WHEN '1079' THEN 'Sage' ELSE 'Ink' END,
 'M', CASE ExternalProductID WHEN '1055' THEN 68.00 WHEN '1079' THEN 82.50 ELSE 96.00 END
FROM ProductSourceMap
WHERE SourceSystem='P2_PUBLIC_REVIEWS' AND ExternalProductID IN ('1055','1079','1078');
INSERT INTO Inventory(StoreID,VariantID,QuantityOnHand,ReorderLevel)
SELECT s.StoreID,v.VariantID,IF(s.StoreID=2,8,25),3
FROM ProductVariant v CROSS JOIN Store s WHERE v.SKU IN ('ED-1055-M','ED-1079-M','ED-1078-M')
AND s.StoreID IN (2,3);
INSERT INTO Promotion(PromoCode,PromotionName,DiscountType,DiscountValue,StartDate,EndDate,Status)
VALUES ('EDIT10','Sample collection discount','Percentage',10,'2026-01-01','2035-12-31','Active');
