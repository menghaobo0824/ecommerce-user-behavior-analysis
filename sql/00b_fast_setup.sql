-- 00b_fast_setup.sql
-- 快速版：CSV 只读一次，先落 Parquet，再从 Parquet 建分析底表
-- 与 00_setup_audit.sql 的区别：不做 6750 万行的 ROW_NUMBER 精确去重、
-- 不做全量 qa_duplicates 分组；重复检查作为后续单独补项，不阻塞主流程。

SET threads = 8;
SET preserve_insertion_order = false;

-- 1) CSV -> Parquet，只扫一次原始 8.4GB CSV
COPY (
  SELECT
    TRY_CAST(REPLACE(CAST(event_time AS VARCHAR), ' UTC', '') AS TIMESTAMP) AS event_ts,
    LOWER(TRIM(event_type)) AS event_type,
    CAST(product_id AS BIGINT) AS product_id,
    CAST(category_id AS BIGINT) AS category_id,
    NULLIF(TRIM(category_code), '') AS category_code,
    NULLIF(TRIM(brand), '') AS brand,
    CAST(price AS DOUBLE) AS price,
    CAST(user_id AS BIGINT) AS user_id,
    user_session
  FROM read_csv_auto('D:/2019-Nov.csv/2019-Nov.csv', header = true)
) TO 'D:/JupyterProject/events_2019_11.parquet'
  (FORMAT PARQUET, COMPRESSION ZSTD);

CREATE OR REPLACE VIEW events_typed AS
SELECT * FROM read_parquet('D:/JupyterProject/events_2019_11.parquet');

-- 2) 轻量 QA（只读 Parquet，不再反复读 CSV）
CREATE OR REPLACE TABLE qa_overview AS
SELECT
  COUNT(*) AS rows,
  COUNT(DISTINCT user_id) AS users,
  COUNT(DISTINCT user_session) AS sessions,
  MIN(event_ts) AS min_event_ts,
  MAX(event_ts) AS max_event_ts
FROM events_typed;

CREATE OR REPLACE TABLE qa_event_mix AS
WITH t AS (
  SELECT event_type, COUNT(*) AS rows
  FROM events_typed
  GROUP BY 1
)
SELECT
  event_type,
  rows,
  ROUND(rows * 100.0 / SUM(rows) OVER (), 2) AS pct
FROM t
ORDER BY rows DESC;

CREATE OR REPLACE TABLE qa_price AS
SELECT
  COUNT(*) AS rows,
  COUNT_IF(price IS NULL) AS price_null,
  COUNT_IF(price < 0) AS price_negative,
  COUNT_IF(price = 0) AS price_zero,
  MIN(price) AS min_price,
  MAX(price) AS max_price,
  QUANTILE_CONT(price, 0.50) AS median_price,
  QUANTILE_CONT(price, 0.99) AS p99_price
FROM events_typed;

-- 3) 清洗底表（不做窗口去重）
CREATE OR REPLACE TABLE events_clean AS
SELECT
  event_ts,
  CAST(event_ts AS DATE) AS event_date,
  CAST(DATE_TRUNC('week', event_ts) AS DATE) AS week_start,
  EXTRACT(hour FROM event_ts) AS event_hour,
  event_type,
  product_id,
  category_id,
  COALESCE(category_code, 'unknown') AS category_code_clean,
  SPLIT_PART(COALESCE(category_code, 'unknown'), '.', 1) AS category_l1,
  COALESCE(brand, 'unknown') AS brand_clean,
  price,
  CASE
    WHEN price < 50 THEN '<50'
    WHEN price < 100 THEN '50-99'
    WHEN price < 200 THEN '100-199'
    WHEN price < 500 THEN '200-499'
    ELSE '500+'
  END AS price_band,
  (price = 0) AS is_zero_price,
  user_id,
  user_session
FROM events_typed
WHERE event_ts IS NOT NULL
  AND event_type IN ('view', 'cart', 'purchase')
  AND price IS NOT NULL
  AND price >= 0;

CREATE OR REPLACE TABLE qa_clean_overview AS
SELECT
  COUNT(*) AS rows,
  COUNT(DISTINCT user_id) AS users,
  COUNT(DISTINCT user_session) AS sessions,
  MIN(event_ts) AS min_event_ts,
  MAX(event_ts) AS max_event_ts
FROM events_clean;

-- 4) 会话与用户汇总
CREATE OR REPLACE TABLE sessions AS
SELECT
  user_session,
  MIN(user_id) AS user_id,
  MIN(event_ts) AS session_start,
  MAX(event_ts) AS session_end,
  MIN(week_start) AS week_start,
  COUNT(*) AS events,
  COUNT_IF(event_type = 'view') AS views,
  COUNT_IF(event_type = 'cart') AS carts,
  COUNT_IF(event_type = 'purchase') AS purchases,
  COUNT(DISTINCT CASE WHEN event_type = 'purchase' THEN product_id END) AS purchased_products,
  COALESCE(SUM(CASE WHEN event_type = 'purchase' THEN price ELSE 0 END), 0) AS revenue,
  MIN(event_ts) FILTER (WHERE event_type = 'view') AS first_view,
  MIN(event_ts) FILTER (WHERE event_type = 'cart') AS first_cart,
  MIN(event_ts) FILTER (WHERE event_type = 'purchase') AS first_purchase,
  ARG_MIN(category_code_clean, event_ts) FILTER (WHERE event_type = 'view') AS first_view_category,
  ARG_MIN(category_l1, event_ts) FILTER (WHERE event_type = 'view') AS first_view_category_l1,
  ARG_MIN(brand_clean, event_ts) FILTER (WHERE event_type = 'view') AS first_view_brand,
  ARG_MIN(price, event_ts) FILTER (WHERE event_type = 'view') AS first_view_price
FROM events_clean
GROUP BY user_session;

CREATE OR REPLACE TABLE session_funnel AS
SELECT
  *,
  (first_view IS NOT NULL) AS has_view,
  (purchases > 0) AS has_purchase,
  (first_view IS NOT NULL AND first_cart IS NOT NULL AND first_cart >= first_view) AS view_then_cart,
  (first_view IS NOT NULL AND first_cart IS NOT NULL AND first_purchase IS NOT NULL
   AND first_cart >= first_view AND first_purchase >= first_cart) AS view_cart_purchase,
  CASE
    WHEN first_view_price IS NULL THEN 'unknown'
    WHEN first_view_price < 50 THEN '<50'
    WHEN first_view_price < 100 THEN '50-99'
    WHEN first_view_price < 200 THEN '100-199'
    WHEN first_view_price < 500 THEN '200-499'
    ELSE '500+'
  END AS first_view_price_band
FROM sessions;

CREATE OR REPLACE TABLE users AS
SELECT
  user_id,
  MIN(event_date) AS first_event_date,
  MAX(event_date) AS last_event_date,
  COUNT(*) AS events,
  COUNT(DISTINCT user_session) AS sessions,
  COUNT(DISTINCT event_date) AS active_days,
  COUNT_IF(event_type = 'view') AS views,
  COUNT_IF(event_type = 'cart') AS carts,
  COUNT_IF(event_type = 'purchase') AS purchases,
  COUNT(DISTINCT CASE WHEN event_type = 'purchase' THEN event_date END) AS purchase_days,
  COALESCE(SUM(CASE WHEN event_type = 'purchase' THEN price ELSE 0 END), 0) AS revenue,
  MIN(event_ts) FILTER (WHERE event_type = 'view') AS first_view,
  MIN(event_ts) FILTER (WHERE event_type = 'cart') AS first_cart,
  MIN(event_ts) FILTER (WHERE event_type = 'purchase') AS first_purchase
FROM events_clean
GROUP BY user_id;

CREATE OR REPLACE TABLE user_funnel AS
SELECT
  *,
  (first_view IS NOT NULL) AS has_view,
  (purchases > 0) AS has_purchase,
  (first_view IS NOT NULL AND first_cart IS NOT NULL AND first_cart >= first_view) AS view_then_cart,
  (first_view IS NOT NULL AND first_cart IS NOT NULL AND first_purchase IS NOT NULL
   AND first_cart >= first_view AND first_purchase >= first_cart) AS view_cart_purchase
FROM users;
