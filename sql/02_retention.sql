-- 02_retention.sql
-- 目标：留存、留存异常日敏感性、复购与 7 日复购
-- 依赖：events_clean（00b_fast_setup.sql / 00_setup_audit.sql）
--       qa_anomaly_dates（00c_daily_quality.sql）

-- ========== 每日留存：按用户首次活跃日期分组 ==========
CREATE OR REPLACE TABLE retention_daily AS
WITH first_active AS (
  SELECT user_id, MIN(event_date) AS first_date
  FROM events_clean
  GROUP BY 1
),
activity AS (
  SELECT DISTINCT user_id, event_date
  FROM events_clean
),
flags AS (
  SELECT
    f.user_id,
    f.first_date,
    MAX(CASE WHEN date_diff('day', f.first_date, a.event_date) = 1 THEN 1 ELSE 0 END) AS d1,
    MAX(CASE WHEN date_diff('day', f.first_date, a.event_date) = 7 THEN 1 ELSE 0 END) AS d7
  FROM first_active f
  LEFT JOIN activity a USING (user_id)
  GROUP BY 1, 2
)
SELECT
  first_date AS cohort_date,
  COUNT(*) AS new_users,
  ROUND(100.0 * AVG(d1), 2) AS d1_retention_pct,
  ROUND(100.0 * AVG(d7), 2) AS d7_retention_pct
FROM flags
WHERE first_date <= DATE '2019-11-23'
GROUP BY 1
ORDER BY 1;

-- ========== 留存敏感性：全量 vs 排除 11-15 异常日 cohort ==========
CREATE OR REPLACE TABLE retention_sensitivity AS
WITH first_active AS (
  SELECT user_id, MIN(event_date) AS first_date
  FROM events_clean
  GROUP BY 1
),
activity AS (
  SELECT DISTINCT user_id, event_date
  FROM events_clean
),
flags AS (
  SELECT
    f.user_id,
    f.first_date,
    MAX(CASE WHEN date_diff('day', f.first_date, a.event_date) = 1 THEN 1 ELSE 0 END) AS d1,
    MAX(CASE WHEN date_diff('day', f.first_date, a.event_date) = 7 THEN 1 ELSE 0 END) AS d7
  FROM first_active f
  LEFT JOIN activity a USING (user_id)
  GROUP BY 1, 2
)
SELECT
  'all' AS version,
  COUNT(*) AS users,
  ROUND(100.0 * AVG(d1), 2) AS d1_pct,
  ROUND(100.0 * AVG(d7), 2) AS d7_pct
FROM flags
WHERE first_date <= DATE '2019-11-23'
UNION ALL
SELECT
  'exclude_anomaly',
  COUNT(*),
  ROUND(100.0 * AVG(d1), 2),
  ROUND(100.0 * AVG(d7), 2)
FROM flags
WHERE first_date <= DATE '2019-11-23'
  AND first_date NOT IN (SELECT event_date FROM qa_anomaly_dates);

-- ========== 复购：11 月内购买天数 >= 2 ==========
CREATE OR REPLACE TABLE buyer_type_summary AS
WITH u AS (
  SELECT
    user_id,
    COUNT(DISTINCT event_date) AS purchase_days,
    SUM(price) AS revenue
  FROM events_clean
  WHERE event_type = 'purchase'
  GROUP BY 1
),
g AS (
  SELECT
    CASE WHEN purchase_days >= 2 THEN '复购用户' ELSE '单次购买用户' END AS buyer_type,
    COUNT(*) AS users,
    SUM(revenue) AS revenue
  FROM u
  GROUP BY 1
)
SELECT
  *,
  ROUND(100.0 * revenue / SUM(revenue) OVER (), 2) AS revenue_share_pct
FROM g
ORDER BY revenue DESC;

-- ========== 7 日复购：只看观察窗口充足的首购用户 ==========
CREATE OR REPLACE TABLE repurchase_summary AS
WITH purchase_days AS (
  SELECT DISTINCT user_id, event_date
  FROM events_clean
  WHERE event_type = 'purchase'
),
first_purchase AS (
  SELECT user_id, MIN(event_date) AS first_purchase_date
  FROM purchase_days
  GROUP BY 1
),
second_purchase AS (
  SELECT
    f.user_id,
    f.first_purchase_date,
    MIN(CASE WHEN p.event_date > f.first_purchase_date THEN p.event_date END) AS second_purchase_date
  FROM first_purchase f
  LEFT JOIN purchase_days p USING (user_id)
  WHERE f.first_purchase_date <= DATE '2019-11-23'
  GROUP BY 1, 2
)
SELECT
  COUNT(*) AS buyers,
  COUNT_IF(second_purchase_date IS NOT NULL) AS repeat_buyers,
  ROUND(100.0 * COUNT_IF(second_purchase_date IS NOT NULL) / COUNT(*), 2) AS repeat_rate_pct,
  COUNT_IF(date_diff('day', first_purchase_date, second_purchase_date) <= 7) AS repeat_7d_buyers,
  ROUND(100.0 * COUNT_IF(date_diff('day', first_purchase_date, second_purchase_date) <= 7) / COUNT(*), 2) AS repeat_7d_rate_pct
FROM second_purchase;
