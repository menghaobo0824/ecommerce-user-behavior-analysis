-- 00c_daily_quality.sql
-- 放在 00_setup_audit.sql（或 00b_fast_setup.sql）之后、01_funnel.sql 之前或之后都可以。
-- 唯一前提：events_clean 已经存在。
-- 作用：按 日期 × event_type 检查完整性，捕捉“某天某类事件整天缺失”的问题。

-- 1. 每日各事件类型数量
CREATE OR REPLACE TABLE qa_daily_event_mix AS
SELECT
  event_date,
  event_type,
  COUNT(*) AS events,
  COUNT(DISTINCT user_id) AS users
FROM events_clean
GROUP BY 1, 2;

-- 2. 日期 × 事件类型完整网格：找出缺失或为 0 的组合
CREATE OR REPLACE TABLE qa_zero_event_days AS
WITH dates AS (
  SELECT DATE '2019-11-01' + CAST(i AS INTEGER) AS event_date
  FROM range(30) t(i)
),
types AS (
  SELECT DISTINCT event_type FROM events_clean
)
SELECT
  d.event_date,
  t.event_type,
  COALESCE(x.events, 0) AS events
FROM dates d
CROSS JOIN types t
LEFT JOIN qa_daily_event_mix x
  ON x.event_date = d.event_date
 AND x.event_type = t.event_type
WHERE COALESCE(x.events, 0) = 0
ORDER BY 1, 2;

-- 3. 已确认的异常日清单（留存敏感性分析会排除这些 cohort）
CREATE OR REPLACE TABLE qa_anomaly_dates AS
SELECT * FROM (
  VALUES
    (DATE '2019-11-15', 'purchase_events_missing',
     'purchase_events=0，前后日期约 2.2 万至 2.5 万；view/cart 正常')
) AS t(event_date, issue, detail);
