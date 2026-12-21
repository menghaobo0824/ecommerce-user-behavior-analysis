-- 04_brand.sql
-- 目标：首次浏览品牌漏斗、同品牌/跨品牌成交
-- 依赖：events_clean、session_funnel（00b_fast_setup.sql / 00_setup_audit.sql）

-- ========== 首次浏览品牌漏斗 ==========
CREATE OR REPLACE TABLE first_view_brand_funnel AS
SELECT
  first_view_brand,
  COUNT(*) AS sessions,
  COUNT_IF(has_purchase) AS purchase_sessions,
  ROUND(100.0 * COUNT_IF(has_purchase) / NULLIF(COUNT(*), 0), 2) AS purchase_rate_pct,
  SUM(revenue) AS revenue
FROM session_funnel
WHERE has_view
GROUP BY 1
ORDER BY revenue DESC;

-- ========== 同品牌 vs 跨品牌成交 ==========
CREATE OR REPLACE TABLE brand_cross_funnel AS
WITH pairs AS (
  SELECT
    s.first_view_brand,
    e.brand_clean AS purchase_brand,
    COUNT(*) AS purchase_events,
    SUM(e.price) AS revenue
  FROM events_clean e
  JOIN session_funnel s
    ON s.user_session = e.user_session
  WHERE e.event_type = 'purchase'
    AND s.has_view
  GROUP BY 1, 2
)
SELECT
  first_view_brand,
  purchase_brand,
  purchase_events,
  ROUND(revenue, 2) AS revenue
FROM pairs;

CREATE OR REPLACE TABLE brand_cross_summary AS
SELECT
  CASE
    WHEN first_view_brand = purchase_brand THEN '同品牌'
    ELSE '跨品牌'
  END AS pattern,
  SUM(purchase_events) AS purchase_events,
  ROUND(SUM(revenue), 2) AS revenue,
  ROUND(100.0 * SUM(revenue) / SUM(SUM(revenue)) OVER (), 2) AS revenue_pct
FROM brand_cross_funnel
GROUP BY 1
ORDER BY revenue DESC;
