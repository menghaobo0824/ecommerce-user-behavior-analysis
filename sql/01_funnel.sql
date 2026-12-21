-- 01_funnel.sql
-- 目标：整体/按天/按周/按分层漏斗；商品、品类、品牌、价格带的效率
-- 依赖：00_setup_audit.sql 的 session_funnel、users、events_clean

-- ========== 整体会话漏斗 ==========
CREATE OR REPLACE TABLE funnel_overall AS
SELECT
  COUNT(*) AS all_sessions,
  COUNT_IF(has_view) AS view_sessions,
  COUNT_IF(view_then_cart) AS cart_sessions,
  COUNT_IF(view_cart_purchase) AS purchase_sessions,
  COUNT_IF(has_purchase) AS any_purchase_sessions
FROM session_funnel;

CREATE OR REPLACE VIEW funnel_overall_rates AS
SELECT
  *,
  ROUND(100.0 * cart_sessions / NULLIF(view_sessions, 0), 2) AS view_to_cart_pct,
  ROUND(100.0 * purchase_sessions / NULLIF(cart_sessions, 0), 2) AS cart_to_purchase_pct,
  ROUND(100.0 * purchase_sessions / NULLIF(view_sessions, 0), 2) AS view_to_purchase_pct,
  ROUND(100.0 * any_purchase_sessions / NULLIF(view_sessions, 0), 2) AS view_to_any_purchase_pct
FROM funnel_overall;

-- ========== 按天漏斗 ==========
CREATE OR REPLACE TABLE funnel_daily AS
SELECT
  CAST(session_start AS DATE) AS ds,
  COUNT(*) AS sessions,
  COUNT_IF(has_view) AS view_sessions,
  COUNT_IF(view_then_cart) AS cart_sessions,
  COUNT_IF(view_cart_purchase) AS purchase_sessions,
  SUM(revenue) AS session_revenue
FROM session_funnel
GROUP BY 1
ORDER BY 1;

CREATE OR REPLACE VIEW funnel_daily_rates AS
SELECT
  *,
  ROUND(100.0 * cart_sessions / NULLIF(view_sessions, 0), 2) AS view_to_cart_pct,
  ROUND(100.0 * purchase_sessions / NULLIF(cart_sessions, 0), 2) AS cart_to_purchase_pct,
  ROUND(100.0 * purchase_sessions / NULLIF(view_sessions, 0), 2) AS view_to_purchase_pct
FROM funnel_daily;

-- ========== 按周漏斗（周一为一周开始） ==========
CREATE OR REPLACE TABLE funnel_by_week AS
SELECT
  week_start,
  COUNT(*) AS sessions,
  COUNT_IF(has_view) AS view_sessions,
  COUNT_IF(view_then_cart) AS cart_sessions,
  COUNT_IF(view_cart_purchase) AS purchase_sessions,
  SUM(revenue) AS session_revenue
FROM session_funnel
GROUP BY 1
ORDER BY 1;

-- ========== 按用户首访品类/价格带分层（会话级） ==========
-- 说明：一个会话可能浏览多个品类，这里用该会话第一个 view 的品类/价格带作为分层口径
CREATE OR REPLACE TABLE funnel_by_first_view_category AS
SELECT
  first_view_category AS category,
  COUNT(*) AS sessions,
  COUNT_IF(has_view) AS view_sessions,
  COUNT_IF(view_then_cart) AS cart_sessions,
  COUNT_IF(view_cart_purchase) AS purchase_sessions,
  SUM(revenue) AS session_revenue
FROM session_funnel
WHERE has_view
GROUP BY 1
ORDER BY view_sessions DESC;

CREATE OR REPLACE VIEW funnel_by_first_view_category_rates AS
SELECT
  *,
  ROUND(100.0 * cart_sessions / NULLIF(view_sessions, 0), 2) AS view_to_cart_pct,
  ROUND(100.0 * purchase_sessions / NULLIF(cart_sessions, 0), 2) AS cart_to_purchase_pct,
  ROUND(100.0 * purchase_sessions / NULLIF(view_sessions, 0), 2) AS view_to_purchase_pct
FROM funnel_by_first_view_category;

CREATE OR REPLACE TABLE funnel_by_first_view_price_band AS
SELECT
  first_view_price_band AS price_band,
  COUNT(*) AS sessions,
  COUNT_IF(has_view) AS view_sessions,
  COUNT_IF(view_then_cart) AS cart_sessions,
  COUNT_IF(view_cart_purchase) AS purchase_sessions,
  SUM(revenue) AS session_revenue
FROM session_funnel
WHERE has_view
GROUP BY 1
ORDER BY view_sessions DESC;

CREATE OR REPLACE VIEW funnel_by_first_view_price_band_rates AS
SELECT
  *,
  ROUND(100.0 * cart_sessions / NULLIF(view_sessions, 0), 2) AS view_to_cart_pct,
  ROUND(100.0 * purchase_sessions / NULLIF(cart_sessions, 0), 2) AS cart_to_purchase_pct,
  ROUND(100.0 * purchase_sessions / NULLIF(view_sessions, 0), 2) AS view_to_purchase_pct
FROM funnel_by_first_view_price_band;

-- 按用户活跃程度分层（会话级）：用用户总访问次数划分，避免 RFM 的购买结果反向污染漏斗
CREATE OR REPLACE TABLE user_activity_segment AS
SELECT
  user_id,
  CASE
    WHEN sessions = 1 THEN '1次访问'
    WHEN sessions <= 3 THEN '2-3次访问'
    ELSE '4次及以上'
  END AS activity_segment,
  sessions,
  active_days,
  events,
  revenue
FROM users;

CREATE OR REPLACE TABLE funnel_by_activity_segment AS
SELECT
  a.activity_segment,
  COUNT(*) AS sessions,
  COUNT_IF(s.has_view) AS view_sessions,
  COUNT_IF(s.view_then_cart) AS cart_sessions,
  COUNT_IF(s.view_cart_purchase) AS purchase_sessions,
  SUM(s.revenue) AS session_revenue
FROM session_funnel s
JOIN user_activity_segment a USING (user_id)
GROUP BY 1
ORDER BY 1;

-- ========== 商品级漏斗 ==========
-- 事件口径：views/carts/purchases 是事件数，不是去重用户数；view_sessions 等是去重会话数
CREATE OR REPLACE TABLE product_funnel AS
SELECT
  product_id,
  ARG_MAX(category_code_clean, event_ts) AS category_code,
  ARG_MAX(category_l1, event_ts) AS category_l1,
  ARG_MAX(brand_clean, event_ts) AS brand,
  COUNT_IF(event_type = 'view') AS views,
  COUNT_IF(event_type = 'cart') AS carts,
  COUNT_IF(event_type = 'purchase') AS purchases,
  COUNT(DISTINCT CASE WHEN event_type = 'view' THEN user_session END) AS view_sessions,
  COUNT(DISTINCT CASE WHEN event_type = 'cart' THEN user_session END) AS cart_sessions,
  COUNT(DISTINCT CASE WHEN event_type = 'purchase' THEN user_session END) AS purchase_sessions,
  COALESCE(SUM(CASE WHEN event_type = 'purchase' THEN price ELSE 0 END), 0) AS revenue,
  AVG(price) AS avg_price,
  CASE
    WHEN AVG(price) < 50 THEN '<50'
    WHEN AVG(price) < 100 THEN '50-99'
    WHEN AVG(price) < 200 THEN '100-199'
    WHEN AVG(price) < 500 THEN '200-499'
    ELSE '500+'
  END AS price_band
FROM events_clean
GROUP BY product_id;

-- ========== 品类/品牌/价格带事件漏斗 ==========
CREATE OR REPLACE TABLE category_event_funnel AS
SELECT
  category_code,
  category_l1,
  SUM(views) AS views,
  SUM(carts) AS carts,
  SUM(purchases) AS purchases,
  SUM(revenue) AS revenue,
  ROUND(100.0 * SUM(carts) / NULLIF(SUM(views), 0), 2) AS view_to_cart_pct,
  ROUND(100.0 * SUM(purchases) / NULLIF(SUM(carts), 0), 2) AS cart_to_purchase_pct,
  ROUND(100.0 * SUM(purchases) / NULLIF(SUM(views), 0), 2) AS view_to_purchase_pct
FROM product_funnel
GROUP BY 1,2;

CREATE OR REPLACE TABLE brand_event_funnel AS
SELECT
  brand,
  SUM(views) AS views,
  SUM(carts) AS carts,
  SUM(purchases) AS purchases,
  SUM(revenue) AS revenue,
  ROUND(100.0 * SUM(carts) / NULLIF(SUM(views), 0), 2) AS view_to_cart_pct,
  ROUND(100.0 * SUM(purchases) / NULLIF(SUM(carts), 0), 2) AS cart_to_purchase_pct,
  ROUND(100.0 * SUM(purchases) / NULLIF(SUM(views), 0), 2) AS view_to_purchase_pct
FROM product_funnel
GROUP BY 1;

CREATE OR REPLACE TABLE price_band_event_funnel AS
SELECT
  price_band,
  SUM(views) AS views,
  SUM(carts) AS carts,
  SUM(purchases) AS purchases,
  SUM(revenue) AS revenue,
  ROUND(100.0 * SUM(carts) / NULLIF(SUM(views), 0), 2) AS view_to_cart_pct,
  ROUND(100.0 * SUM(purchases) / NULLIF(SUM(carts), 0), 2) AS cart_to_purchase_pct,
  ROUND(100.0 * SUM(purchases) / NULLIF(SUM(views), 0), 2) AS view_to_purchase_pct
FROM product_funnel
GROUP BY 1;

-- ========== 用户级漏斗 ==========
CREATE OR REPLACE TABLE user_funnel_overall AS
SELECT
  COUNT(*) AS all_users,
  COUNT_IF(has_view) AS view_users,
  COUNT_IF(view_then_cart) AS cart_users,
  COUNT_IF(view_cart_purchase) AS purchase_users,
  COUNT_IF(has_purchase) AS any_purchase_users
FROM user_funnel;

CREATE OR REPLACE VIEW user_funnel_overall_rates AS
SELECT
  *,
  ROUND(100.0 * cart_users / NULLIF(view_users, 0), 2) AS view_to_cart_pct,
  ROUND(100.0 * purchase_users / NULLIF(cart_users, 0), 2) AS cart_to_purchase_pct,
  ROUND(100.0 * purchase_users / NULLIF(view_users, 0), 2) AS view_to_purchase_pct
FROM user_funnel_overall;
