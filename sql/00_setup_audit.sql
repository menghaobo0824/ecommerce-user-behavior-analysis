-- 00_setup_audit.sql
-- 目标：读取原始 CSV、做数据体检、生成清洗后的分析底表与用户/会话汇总
-- 适用：DuckDB 2.x；Windows 路径用正斜杠
-- 注意：先跑 qa_* 表，确认重复率/缺失率后再决定是否使用去重后的 events_clean

CREATE OR REPLACE VIEW events_raw AS
SELECT *
FROM read_csv_auto('D:/2019-Nov.csv/2019-Nov.csv', header = true);

CREATE OR REPLACE VIEW events_raw_typed AS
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
FROM events_raw;

-- ========== 数据体检 ==========
CREATE OR REPLACE TABLE qa_overview AS
SELECT
  COUNT(*) AS rows,
  COUNT(DISTINCT user_id) AS users,
  COUNT(DISTINCT user_session) AS sessions,
  MIN(event_ts) AS min_event_ts,
  MAX(event_ts) AS max_event_ts
FROM events_raw_typed;

CREATE OR REPLACE TABLE qa_event_mix AS
WITH t AS (
  SELECT event_type, COUNT(*) AS rows
  FROM events_raw_typed
  GROUP BY 1
)
SELECT
  event_type,
  rows,
  ROUND(rows * 100.0 / SUM(rows) OVER (), 2) AS pct
FROM t
ORDER BY rows DESC;

CREATE OR REPLACE TABLE qa_missing AS
SELECT
  COUNT(*) AS rows,
  COUNT_IF(category_code IS NULL) AS category_code_null,
  ROUND(100.0 * COUNT_IF(category_code IS NULL) / COUNT(*), 2) AS category_code_null_pct,
  COUNT_IF(brand IS NULL) AS brand_null,
  ROUND(100.0 * COUNT_IF(brand IS NULL) / COUNT(*), 2) AS brand_null_pct,
  COUNT_IF(price IS NULL) AS price_null,
  ROUND(100.0 * COUNT_IF(price IS NULL) / COUNT(*), 2) AS price_null_pct,
  COUNT_IF(user_session IS NULL) AS session_null,
  ROUND(100.0 * COUNT_IF(user_session IS NULL) / COUNT(*), 2) AS session_null_pct
FROM events_raw_typed;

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
FROM events_raw_typed;

-- 精确完全重复（已按清洗前字段判断）；若 duplicate_rows 很大，先查采集链路
CREATE OR REPLACE TABLE qa_duplicates AS
WITH d AS (
  SELECT
    event_time, event_type, product_id, category_id, category_code,
    brand, price, user_id, user_session, COUNT(*) AS c
  FROM events_raw
  GROUP BY 1,2,3,4,5,6,7,8,9
  HAVING COUNT(*) > 1
)
SELECT
  COALESCE(SUM(c - 1), 0) AS duplicate_rows,
  COUNT(*) AS duplicate_groups,
  COALESCE(SUM(c), 0) AS rows_in_duplicate_groups
FROM d;

-- ========== 清洗底表 ==========
-- 规则：
-- 1) 过滤非法事件类型与负价/空价
-- 2) 缺失 brand/category 保留为 unknown，不删除（缺失本身是业务信号）
-- 3) 精确去重：同一时间、事件、商品、用户、会话、价格只保留 1 行
-- 4) 价格 0 保留，仅打标；不要为了“干净”把 0 元事件删掉
CREATE OR REPLACE TABLE events_clean AS
WITH base AS (
  SELECT
    event_ts,
    CAST(event_ts AS DATE) AS event_date,
    CAST(DATE_TRUNC('week', event_ts) AS DATE) AS week_start,
    EXTRACT(hour FROM event_ts) AS event_hour,
    event_type,
    product_id,
    category_id,
    COALESCE(category_code, 'unknown') AS category_code_clean,
    COALESCE(brand, 'unknown') AS brand_clean,
    price,
    user_id,
    user_session
  FROM events_raw_typed
  WHERE event_ts IS NOT NULL
    AND event_type IN ('view', 'cart', 'purchase')
    AND price IS NOT NULL
    AND price >= 0
),
ranked AS (
  SELECT
    *,
    ROW_NUMBER() OVER (
      PARTITION BY event_ts, event_type, product_id, category_id,
                   category_code_clean, brand_clean, price, user_id, user_session
      ORDER BY event_ts
    ) AS rn
  FROM base
)
SELECT
  event_ts,
  event_date,
  week_start,
  event_hour,
  event_type,
  product_id,
  category_id,
  category_code_clean,
  SPLIT_PART(category_code_clean, '.', 1) AS category_l1,
  brand_clean,
  price,
  CASE
    WHEN price < 50 THEN '<50'
    WHEN price < 100 THEN '50-99'
    WHEN price < 200 THEN '100-199'
    WHEN price < 500 THEN '200-499'
    ELSE '500+'
  END AS price_band,
  CASE WHEN price = 0 THEN true ELSE false END AS is_zero_price,
  user_id,
  user_session
FROM ranked
WHERE rn = 1;

CREATE OR REPLACE TABLE qa_clean_overview AS
SELECT
  COUNT(*) AS rows,
  COUNT(DISTINCT user_id) AS users,
  COUNT(DISTINCT user_session) AS sessions,
  MIN(event_ts) AS min_event_ts,
  MAX(event_ts) AS max_event_ts
FROM events_clean;

-- ========== 会话汇总 ==========
-- 严格漏斗：view 在 cart 之前，cart 在 purchase 之前（时间相同也算通过）
-- 宽松口径另给 has_purchase，避免“直接购买没加购”被完全忽略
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

-- ========== 用户汇总 ==========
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
