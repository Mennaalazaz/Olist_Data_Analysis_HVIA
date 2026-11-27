USE Olist_Analytics;
GO

/* ============================================================   
   1. CREATE ZIP CODE LOOKUP TABLE   
   ============================================================ */
CREATE TABLE dbo.geolocation_zip (
    geolocation_zip_code_prefix INT NOT NULL,

    CONSTRAINT PK_geolocation_zip
        PRIMARY KEY (geolocation_zip_code_prefix)
);
GO

/* ============================================================   
   2. INSERT UNIQUE ZIP CODES FROM GEOLOCATIONS   
   ============================================================ */
INSERT INTO dbo.geolocation_zip (geolocation_zip_code_prefix)
SELECT DISTINCT geolocation_zip_code_prefix 
FROM dbo.geolocations_cleaned 
WHERE geolocation_zip_code_prefix IS NOT NULL;
GO

/* ============================================================   
   3. INSERT MISSING ZIP CODES FROM CUSTOMERS & SELLERS 
   (Prevents Foreign Key Conflict )
   ============================================================ */
INSERT INTO dbo.geolocation_zip (geolocation_zip_code_prefix)
SELECT DISTINCT c.customer_zip_code_prefix
FROM dbo.customers_cleaned c
WHERE c.customer_zip_code_prefix IS NOT NULL
  AND c.customer_zip_code_prefix NOT IN (
      SELECT geolocation_zip_code_prefix FROM dbo.geolocation_zip
  );

INSERT INTO dbo.geolocation_zip (geolocation_zip_code_prefix)
SELECT DISTINCT s.seller_zip_code_prefix
FROM dbo.sellers_cleaned s
WHERE s.seller_zip_code_prefix IS NOT NULL
  AND s.seller_zip_code_prefix NOT IN (
      SELECT geolocation_zip_code_prefix FROM dbo.geolocation_zip
  );
GO

/* ============================================================   
   4. APPLY ALL FOREIGN KEY CONSTRAINTS   
   ============================================================ */

-- Geolocations -> Zip Code Lookup
ALTER TABLE dbo.geolocations_cleaned
ADD CONSTRAINT FK_geolocations_zip
FOREIGN KEY (geolocation_zip_code_prefix)
REFERENCES dbo.geolocation_zip (geolocation_zip_code_prefix);

-- Customers -> Zip Code Lookup
ALTER TABLE dbo.customers_cleaned
ADD CONSTRAINT FK_customers_geolocation
FOREIGN KEY (customer_zip_code_prefix)
REFERENCES dbo.geolocation_zip (geolocation_zip_code_prefix);

-- Sellers -> Zip Code Lookup
ALTER TABLE dbo.sellers_cleaned
ADD CONSTRAINT FK_sellers_geolocation
FOREIGN KEY (seller_zip_code_prefix)
REFERENCES dbo.geolocation_zip (geolocation_zip_code_prefix);

-- Orders -> Customers
ALTER TABLE dbo.orders_cleaned
ADD CONSTRAINT FK_orders_customer
FOREIGN KEY (customer_id)
REFERENCES dbo.customers_cleaned (customer_id);

-- Order Payments -> Orders
ALTER TABLE dbo.order_payments_cleaned
ADD CONSTRAINT FK_order_payments_orders
FOREIGN KEY (order_id)
REFERENCES dbo.orders_cleaned (order_id);

-- Order Reviews -> Orders
ALTER TABLE dbo.order_reviews_cleaned
ADD CONSTRAINT FK_order_reviews_orders
FOREIGN KEY (order_id)
REFERENCES dbo.orders_cleaned (order_id);

-- Order Items -> Orders
ALTER TABLE dbo.order_items_cleaned
ADD CONSTRAINT FK_order_items_orders
FOREIGN KEY (order_id)
REFERENCES dbo.orders_cleaned (order_id);

-- Order Items -> Products
ALTER TABLE dbo.order_items_cleaned
ADD CONSTRAINT FK_order_items_products
FOREIGN KEY (product_id)
REFERENCES dbo.products_cleaned (product_id);

-- Order Items -> Sellers
ALTER TABLE dbo.order_items_cleaned
ADD CONSTRAINT FK_order_items_sellers
FOREIGN KEY (seller_id)
REFERENCES dbo.sellers_cleaned (seller_id);
GO

/* ============================================================   
   5. Create views
   ============================================================ */

-- 1. Master Order-Item Fact View (vw_order_item_details)
CREATE VIEW dbo.vw_order_item_details AS
SELECT 
    oi.order_id,
    oi.order_item_id,
    o.order_status,
    o.order_purchase_timestamp,
    o.order_approved_at,
    o.order_delivered_carrier_date,
    o.order_delivered_customer_date,
    o.order_estimated_delivery_date,
    -- Financial metrics
    oi.price,
    oi.freight_value,
    (oi.price + oi.freight_value) AS total_item_value,
    oi.shipping_limit_date,
    -- Product details
    p.product_id,
    p.product_category_name,
    p.product_category_name_english,
    p.product_weight_g,
    -- Customer details
    c.customer_id,
    c.customer_unique_id,
    c.customer_city,
    c.customer_state,
    c.customer_zip_code_prefix,
    -- Seller details
    s.seller_id,
    s.seller_city,
    s.seller_state,
    s.seller_zip_code_prefix
FROM dbo.order_items_cleaned oi
INNER JOIN dbo.orders_cleaned o ON oi.order_id = o.order_id
INNER JOIN dbo.products_cleaned p ON oi.product_id = p.product_id
INNER JOIN dbo.customers_cleaned c ON o.customer_id = c.customer_id
INNER JOIN dbo.sellers_cleaned s ON oi.seller_id = s.seller_id;
GO

select * from vw_order_item_details

-- 2. Order Payments Summary View (vw_order_payments_summary)
CREATE VIEW dbo.vw_order_payments_summary AS
SELECT 
    order_id,
    COUNT(payment_sequential) AS total_payment_installments_count,
    MAX(payment_installments) AS max_installments,
    SUM(payment_value) AS total_payment_value,
    -- Captures primary payment type (handling multi-payment orders via aggregation or max)
    MAX(payment_type) AS primary_payment_type
FROM dbo.order_payments_cleaned
GROUP BY order_id;
GO

select * from vw_order_payments_summary

-- 3.Order Reviews Summary View (vw_order_reviews_summary)
CREATE VIEW dbo.vw_order_reviews_summary AS
SELECT 
    order_id,
    review_id,
    review_score,
    review_comment_title,
    review_comment_message,
    review_creation_date,
    review_answer_timestamp
FROM dbo.order_reviews_cleaned;
GO

select * from vw_order_reviews_summary

-- 4.Comprehensive Order 360 View (vw_orders_360)
CREATE VIEW dbo.vw_orders_360 AS
SELECT 
    o.order_id,
    o.customer_id,
    c.customer_unique_id,
    c.customer_city,
    c.customer_state,
    o.order_status,
    o.order_purchase_timestamp,
    o.order_delivered_customer_date,
    o.order_estimated_delivery_date,
    -- Delivery Performance Flag (1 if late, 0 if on time)
    CASE 
        WHEN o.order_delivered_customer_date > o.order_estimated_delivery_date THEN 1 
        ELSE 0 
    END AS is_delivery_late,
    p.total_payment_value,
    p.primary_payment_type,
    r.review_score,
    r.review_comment_message
FROM dbo.orders_cleaned o
INNER JOIN dbo.customers_cleaned c ON o.customer_id = c.customer_id
LEFT JOIN dbo.vw_order_payments_summary p ON o.order_id = p.order_id
LEFT JOIN dbo.order_reviews_cleaned r ON o.order_id = r.order_id;
GO

select * from vw_orders_360

-- 5. Geolocation Lookup Map View (vw_geolocation_mapping)
CREATE VIEW dbo.vw_geolocation_mapping AS
SELECT 
    geolocation_zip_code_prefix,
    AVG(geolocation_lat) AS geolocation_lat,
    AVG(geolocation_lng) AS geolocation_lng,
    MAX(geolocation_city) AS geolocation_city,
    MAX(geolocation_state) AS geolocation_state
FROM dbo.geolocations_cleaned
GROUP BY geolocation_zip_code_prefix;
GO

select * from vw_geolocation_mapping