-- 03_rfm.sql
-- 目标：最终 RFM 分层。主分层用 R（最近购买）与 M（消费金额），
--       F 用绝对购买天数（1/2/3/4-5/6+）作为画像，不作为主分层门槛。
-- 依赖：events_clean（00b_fast_setup.sql / 00_setup_audit.sql）

-- ========== 基础 RFM 表 ==========
CREATE OR REPLACE TABLE rfm_scored_v2 AS
WITH purchase AS (
  SELECT user_id, event_date, price
  FROM events_clean
  WHERE event_type = 'purchase'
),
rfm AS (
  SELECT
    user_id,
    date_diff('day', MAX(event_date), DATE '2019-11-30') AS recency_days,
    COUNT(DISTINCT event_date) AS frequency,
    SUM(price) AS monetary
  FROM purchase
  GROUP BY 1
)
SELECT
  user_id,
  recency_days,
  frequency,
  monetary,
  6 - NTILE(5) OVER (ORDER BY recency_days) AS r_score,
  CASE
    WHEN frequency = 1 THEN 1
    WHEN frequency = 2 THEN 2
    WHEN frequency = 3 THEN 3
    WHEN frequency BETWEEN 4 AND 5 THEN 4
    ELSE 5
  END AS f_score,
  NTILE(5) OVER (ORDER BY monetary) AS m_score
FROM rfm;

-- ========== 分数核对：M 分档的金额范围 ==========
CREATE OR REPLACE TABLE rfm_score_check AS
SELECT
  m_score,
  COUNT(*) AS users,
  ROUND(MIN(monetary), 2) AS min_monetary,
  ROUND(AVG(monetary), 2) AS avg_monetary,
  ROUND(MAX(monetary), 2) AS max_monetary
FROM rfm_scored_v2
GROUP BY 1
ORDER BY 1;

-- ========== 购买频次分布（说明为什么不用 F 做主分层） ==========
CREATE OR REPLACE TABLE rfm_frequency_distribution AS
SELECT
  frequency,
  COUNT(*) AS users,
  ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS user_share_pct
FROM rfm_scored_v2
GROUP BY 1
ORDER BY 1;

-- ========== 最终 R × M 分层 ==========
CREATE OR REPLACE TABLE rfm_segment_summary AS
WITH seg AS (
  SELECT
    *,
    CASE
      WHEN r_score >= 4 AND m_score >= 4 THEN '高价值活跃'
      WHEN r_score <= 2 AND m_score >= 4 THEN '高价值流失风险'
      WHEN r_score >= 4 AND m_score <= 2 THEN '低价值活跃'
      WHEN r_score <= 2 AND m_score <= 2 THEN '低价值沉默'
      ELSE '中间层'
    END AS segment
  FROM rfm_scored_v2
)
SELECT
  segment,
  COUNT(*) AS users,
  ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS user_share_pct,
  ROUND(SUM(monetary), 2) AS revenue,
  ROUND(100.0 * SUM(monetary) / SUM(SUM(monetary)) OVER (), 2) AS revenue_share_pct,
  ROUND(AVG(recency_days), 1) AS avg_recency_days,
  ROUND(AVG(frequency), 2) AS avg_frequency,
  ROUND(AVG(monetary), 2) AS avg_monetary
FROM seg
GROUP BY 1
ORDER BY revenue DESC;

-- ========== 用户级分层（便于导出高价值名单） ==========
CREATE OR REPLACE TABLE rfm_segment_users AS
SELECT
  *,
  CASE
    WHEN r_score >= 4 AND m_score >= 4 THEN '高价值活跃'
    WHEN r_score <= 2 AND m_score >= 4 THEN '高价值流失风险'
    WHEN r_score >= 4 AND m_score <= 2 THEN '低价值活跃'
    WHEN r_score <= 2 AND m_score <= 2 THEN '低价值沉默'
    ELSE '中间层'
  END AS segment
FROM rfm_scored_v2;
