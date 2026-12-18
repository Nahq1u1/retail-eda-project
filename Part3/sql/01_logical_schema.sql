-- =====================================================================
-- Part II, Step 1: logical schema generated from the Part I ER model
-- Target DBMS: MySQL 8.x (InnoDB, utf8mb4)
-- Rules used to translate the ER model:
--   * every entity becomes a table, every attribute becomes a column
--   * a weak entity gets a composite primary key (parent key + partial key)
--   * a 1:N relationship becomes a foreign key on the "many" side
--   * the recursive relationship (Category) is a foreign key to itself
--   * ShipmentItem / ReturnItem use composite foreign keys so that the
--     order line, the shipment/return and the order always agree
-- This script is the direct translation. Optimizations are in 02_optimization.sql
-- =====================================================================

DROP DATABASE IF EXISTS retail_eda;
CREATE DATABASE retail_eda CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE retail_eda;

-- ---------------------------------------------------------------------
-- Customer group
-- ---------------------------------------------------------------------
CREATE TABLE Customer (
  CustomerID      INT AUTO_INCREMENT PRIMARY KEY,
  FirstName       VARCHAR(50),
  LastName        VARCHAR(50),
  Email           VARCHAR(100),
  Phone           VARCHAR(20),
  DOB             DATE,
  JoinDate        DATE,
  LegacyOnlineID  VARCHAR(30),
  LegacyPOSID     VARCHAR(30),
  LegacyMemberID  VARCHAR(30)
) ENGINE=InnoDB;

CREATE TABLE CustomerAddress (
  AddressID    INT AUTO_INCREMENT PRIMARY KEY,
  CustomerID   INT NOT NULL,
  AddressType  VARCHAR(20),
  Street       VARCHAR(100),
  City         VARCHAR(50),
  State        VARCHAR(30),
  Zip          VARCHAR(10),
  CONSTRAINT fk_custaddr_customer FOREIGN KEY (CustomerID) REFERENCES Customer(CustomerID)
) ENGINE=InnoDB;

CREATE TABLE MembershipAccount (
  MemberID       INT AUTO_INCREMENT PRIMARY KEY,
  CustomerID     INT NOT NULL,
  Tier           VARCHAR(20),
  PointsBalance  INT,
  StartDate      DATE,
  EndDate        DATE,
  CONSTRAINT fk_member_customer FOREIGN KEY (CustomerID) REFERENCES Customer(CustomerID)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- Product and store group
-- ---------------------------------------------------------------------
CREATE TABLE Category (
  CategoryID        INT AUTO_INCREMENT PRIMARY KEY,
  CategoryName      VARCHAR(50) NOT NULL,
  ParentCategoryID  INT NULL,
  CONSTRAINT fk_category_parent FOREIGN KEY (ParentCategoryID) REFERENCES Category(CategoryID)
) ENGINE=InnoDB;

CREATE TABLE Product (
  ProductID    INT AUTO_INCREMENT PRIMARY KEY,
  ProductName  VARCHAR(100) NOT NULL,
  CategoryID   INT NOT NULL,
  Brand        VARCHAR(50),
  UnitPrice    DECIMAL(10,2),
  Status       VARCHAR(20),
  CONSTRAINT fk_product_category FOREIGN KEY (CategoryID) REFERENCES Category(CategoryID)
) ENGINE=InnoDB;

CREATE TABLE ProductVariant (
  VariantID      INT AUTO_INCREMENT PRIMARY KEY,
  ProductID      INT NOT NULL,
  SKU            VARCHAR(50) NOT NULL,
  Color          VARCHAR(30),
  Size           VARCHAR(30),
  PriceOverride  DECIMAL(10,2) NULL,
  CONSTRAINT uq_variant_sku UNIQUE (SKU),
  CONSTRAINT fk_variant_product FOREIGN KEY (ProductID) REFERENCES Product(ProductID)
) ENGINE=InnoDB;

CREATE TABLE Store (
  StoreID    INT AUTO_INCREMENT PRIMARY KEY,
  StoreName  VARCHAR(100) NOT NULL,
  StoreType  VARCHAR(20),
  Street     VARCHAR(100),
  City       VARCHAR(50),
  State      VARCHAR(30),
  Zip        VARCHAR(10)
) ENGINE=InnoDB;

CREATE TABLE Inventory (
  StoreID         INT NOT NULL,
  VariantID       INT NOT NULL,
  QuantityOnHand  INT NOT NULL DEFAULT 0,
  ReorderLevel    INT,
  PRIMARY KEY (StoreID, VariantID),
  CONSTRAINT fk_inv_store   FOREIGN KEY (StoreID)   REFERENCES Store(StoreID),
  CONSTRAINT fk_inv_variant FOREIGN KEY (VariantID) REFERENCES ProductVariant(VariantID)
) ENGINE=InnoDB;

CREATE TABLE InventoryTransaction (
  TransactionID    INT AUTO_INCREMENT PRIMARY KEY,
  StoreID          INT NOT NULL,
  VariantID        INT NOT NULL,
  TransactionType  VARCHAR(20),
  QuantityChange   INT NOT NULL,
  TransactionDate  DATETIME NOT NULL,
  ReferenceType    VARCHAR(20),
  ReferenceID      VARCHAR(40),
  Notes            VARCHAR(255),
  CONSTRAINT fk_invtx_inventory FOREIGN KEY (StoreID, VariantID) REFERENCES Inventory(StoreID, VariantID)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- Order group
-- ---------------------------------------------------------------------
CREATE TABLE Orders (            -- ORDER is a reserved word in SQL
  OrderID         INT AUTO_INCREMENT PRIMARY KEY,
  CustomerID      INT NOT NULL,
  StoreID         INT NOT NULL,
  Channel         VARCHAR(20),
  OrderDate       DATETIME NOT NULL,
  OrderStatus     VARCHAR(20),
  Subtotal        DECIMAL(10,2) NOT NULL DEFAULT 0,
  DiscountAmount  DECIMAL(10,2) NOT NULL DEFAULT 0,
  TaxAmount       DECIMAL(10,2) NOT NULL DEFAULT 0,
  ShippingFee     DECIMAL(10,2) NOT NULL DEFAULT 0,
  CurrencyCode    CHAR(3) NOT NULL DEFAULT 'USD',
  TotalAmount     DECIMAL(10,2) NOT NULL DEFAULT 0,
  CONSTRAINT fk_orders_customer FOREIGN KEY (CustomerID) REFERENCES Customer(CustomerID),
  CONSTRAINT fk_orders_store    FOREIGN KEY (StoreID)    REFERENCES Store(StoreID)
) ENGINE=InnoDB;

CREATE TABLE OrderAddress (
  OrderAddressID  INT AUTO_INCREMENT PRIMARY KEY,
  OrderID         INT NOT NULL,
  AddressType     VARCHAR(20) NOT NULL,
  RecipientName   VARCHAR(100),
  Street          VARCHAR(100),
  City            VARCHAR(50),
  State           VARCHAR(30),
  Zip             VARCHAR(10),
  Country         VARCHAR(50),
  Phone           VARCHAR(20),
  CONSTRAINT uq_orderaddr UNIQUE (OrderID, AddressType),
  CONSTRAINT fk_orderaddr_order FOREIGN KEY (OrderID) REFERENCES Orders(OrderID)
) ENGINE=InnoDB;

CREATE TABLE OrderItem (
  OrderID     INT NOT NULL,
  LineNumber  INT NOT NULL,
  VariantID   INT NOT NULL,
  Quantity    INT NOT NULL,
  UnitPrice   DECIMAL(10,2) NOT NULL,
  PRIMARY KEY (OrderID, LineNumber),
  CONSTRAINT fk_orderitem_order   FOREIGN KEY (OrderID)   REFERENCES Orders(OrderID),
  CONSTRAINT fk_orderitem_variant FOREIGN KEY (VariantID) REFERENCES ProductVariant(VariantID)
) ENGINE=InnoDB;

CREATE TABLE Promotion (
  PromotionID    INT AUTO_INCREMENT PRIMARY KEY,
  PromoCode      VARCHAR(50),
  PromotionName  VARCHAR(100),
  DiscountType   VARCHAR(20),
  DiscountValue  DECIMAL(10,2),
  StartDate      DATETIME,
  EndDate        DATETIME,
  Status         VARCHAR(20),
  CONSTRAINT uq_promo_code UNIQUE (PromoCode)
) ENGINE=InnoDB;

CREATE TABLE OrderPromotion (
  OrderID          INT NOT NULL,
  PromotionID      INT NOT NULL,
  DiscountApplied  DECIMAL(10,2) NOT NULL,
  PRIMARY KEY (OrderID, PromotionID),
  CONSTRAINT fk_orderpromo_order FOREIGN KEY (OrderID)     REFERENCES Orders(OrderID),
  CONSTRAINT fk_orderpromo_promo FOREIGN KEY (PromotionID) REFERENCES Promotion(PromotionID)
) ENGINE=InnoDB;

CREATE TABLE Payment (
  PaymentID      INT AUTO_INCREMENT PRIMARY KEY,
  OrderID        INT NOT NULL,
  PaymentMethod  VARCHAR(20),
  Amount         DECIMAL(10,2) NOT NULL,
  PaymentDate    DATETIME,
  PaymentStatus  VARCHAR(20),
  CONSTRAINT fk_payment_order FOREIGN KEY (OrderID) REFERENCES Orders(OrderID)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- Fulfillment and service group
-- ---------------------------------------------------------------------
CREATE TABLE Carrier (
  CarrierID    INT AUTO_INCREMENT PRIMARY KEY,
  CarrierName  VARCHAR(50) NOT NULL,
  Phone        VARCHAR(20)
) ENGINE=InnoDB;

CREATE TABLE Shipment (
  ShipmentID      INT AUTO_INCREMENT PRIMARY KEY,
  OrderID         INT NOT NULL,
  CarrierID       INT NOT NULL,
  TrackingNumber  VARCHAR(40),
  ShipDate        DATE,
  DeliveredDate   DATE,
  ShipmentStatus  VARCHAR(20),
  CONSTRAINT uq_shipment_order UNIQUE (ShipmentID, OrderID),   -- needed by ShipmentItem
  CONSTRAINT fk_shipment_order   FOREIGN KEY (OrderID)   REFERENCES Orders(OrderID),
  CONSTRAINT fk_shipment_carrier FOREIGN KEY (CarrierID) REFERENCES Carrier(CarrierID)
) ENGINE=InnoDB;

CREATE TABLE ShipmentItem (
  ShipmentID       INT NOT NULL,
  OrderID          INT NOT NULL,
  LineNumber       INT NOT NULL,
  ShippedQuantity  INT NOT NULL,
  PRIMARY KEY (ShipmentID, LineNumber),
  CONSTRAINT fk_shipitem_shipment  FOREIGN KEY (ShipmentID, OrderID)  REFERENCES Shipment(ShipmentID, OrderID),
  CONSTRAINT fk_shipitem_orderitem FOREIGN KEY (OrderID, LineNumber)  REFERENCES OrderItem(OrderID, LineNumber)
) ENGINE=InnoDB;

CREATE TABLE ReturnRequest (
  ReturnID      INT AUTO_INCREMENT PRIMARY KEY,
  OrderID       INT NOT NULL,
  StoreID       INT NOT NULL,
  ReturnDate    DATE,
  ReturnStatus  VARCHAR(20),
  RefundAmount  DECIMAL(10,2) NOT NULL DEFAULT 0,
  CONSTRAINT uq_return_order UNIQUE (ReturnID, OrderID),       -- needed by ReturnItem
  CONSTRAINT fk_return_order FOREIGN KEY (OrderID) REFERENCES Orders(OrderID),
  CONSTRAINT fk_return_store FOREIGN KEY (StoreID) REFERENCES Store(StoreID)
) ENGINE=InnoDB;

CREATE TABLE ReturnItem (
  ReturnID        INT NOT NULL,
  OrderID         INT NOT NULL,
  LineNumber      INT NOT NULL,
  ReturnQuantity  INT NOT NULL,
  Reason          VARCHAR(100),
  RefundAmount    DECIMAL(10,2) NOT NULL DEFAULT 0,
  PRIMARY KEY (ReturnID, LineNumber),
  CONSTRAINT fk_retitem_return    FOREIGN KEY (ReturnID, OrderID)   REFERENCES ReturnRequest(ReturnID, OrderID),
  CONSTRAINT fk_retitem_orderitem FOREIGN KEY (OrderID, LineNumber) REFERENCES OrderItem(OrderID, LineNumber)
) ENGINE=InnoDB;

CREATE TABLE SupportTicket (
  TicketID      INT AUTO_INCREMENT PRIMARY KEY,
  CustomerID    INT NOT NULL,
  OrderID       INT NULL,
  IssueType     VARCHAR(30),
  OpenDate      DATETIME NOT NULL,
  CloseDate     DATETIME NULL,
  TicketStatus  VARCHAR(20),
  CONSTRAINT fk_ticket_customer FOREIGN KEY (CustomerID) REFERENCES Customer(CustomerID),
  CONSTRAINT fk_ticket_order    FOREIGN KEY (OrderID)    REFERENCES Orders(OrderID)
) ENGINE=InnoDB;
