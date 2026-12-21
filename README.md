# 电商用户行为分析（2019-11）

**作者：** 孟浩博　｜　**发布日期：** 2026-12-21　｜　**GitHub：** [menghaobo0824/ecommerce-user-behavior-analysis](https://github.com/menghaobo0824/ecommerce-user-behavior-analysis)

基于 2019 年 11 月公开电商行为日志（67,501,979 行），使用 DuckDB/SQL 完成数据清洗、漏斗、品类与品牌分析、留存、复购和 RFM 分层，输出可复现的结果表。

## 项目背景与目标

**业务问题**

- 用户在浏览、加购、购买之间的转化情况如何，主要流失环节在哪里。
- 不同价格带、品类、品牌的流量与收入分布如何。
- 用户首次活跃后的 D1/D7 留存，以及首购后的 7 日复购情况。
- 哪些用户层贡献主要收入，哪些层存在流失风险。

**分析目标**

1. 建立统一的会话、用户、购买和留存口径。
2. 产出可核查的漏斗、分层和复购结果。
3. 记录数据处理中的异常与局限，避免把缺失或异常当作业务结论。

**读者对象**

数据分析、商业分析、经营分析岗位的招聘方，以及需要复用项目结果的读者。

**范围**

本项目为描述性分析，不包含预测建模、A/B 实验或因果推断。`price` 只作为成交金额字段使用，不涉及成本、利润、退款或退款率。

## 数据背景

| 项目 | 内容 |
|---|---|
| 数据来源 | Kaggle 数据集 [eCommerce behavior data from multi category store](https://www.kaggle.com/datasets/mkechinov/ecommerce-behavior-data-from-multi-category-store)，作者 Michael Kechinov（REES46）；文件 `2019-Nov.csv`；下载日期 2026-12-20 |
| 业务场景 | 多品类电商站点的用户行为事件日志 |
| 时间范围 | 2019-11-01 00:00:00 至 2019-11-30 23:59:59（UTC） |
| 原始行数 | 67,501,979 行 |
| 原始文件 | 9,006,762,395 字节，约 8.39 GiB；本地 CSV，不随仓库提交 |
| 粒度 | 一行一条行为事件：用户 × 会话 × 商品 × 时间 |
| 去重用户数 | 3,696,117 |
| 去重会话数 | 13,776,050 |
| 事件类型 | `view` 63,556,110 行（94.15%）；`cart` 3,028,930 行（4.49%）；`purchase` 916,939 行（1.36%） |
| 敏感信息 | 数据无姓名、邮箱、电话等直接身份字段；`user_id`、`user_session` 为匿名标识。本文不进行重识别 |

### 数据来源与引用

- 数据集：[eCommerce behavior data from multi category store](https://www.kaggle.com/datasets/mkechinov/ecommerce-behavior-data-from-multi-category-store)，作者 Michael Kechinov（REES46）。
- 下载日期：2026-12-20；使用文件：`2019-Nov.csv`。
- 许可：Kaggle 页面标注 **Data files © Original Authors**；作者说明可免费使用，但需注明数据集页面和 [REES46 Marketing Platform](https://rees46.com) 来源。
- 引用格式：Kechinov, M. (2019). *eCommerce behavior data from multi category store* [Data set]. Kaggle. https://www.kaggle.com/datasets/mkechinov/ecommerce-behavior-data-from-multi-category-store
- 本仓库不提交原始 CSV；复现时需从上述来源下载。

### 字段说明

| 字段 | 类型 | 含义 | 备注 |
|---|---|---|---|
| `event_time` | VARCHAR（原始） | 事件时间字符串，带 `UTC` 后缀 | 清洗后转为 `event_ts` `TIMESTAMP` |
| `event_type` | VARCHAR | 事件类型 | 枚举：`view`、`cart`、`purchase` |
| `product_id` | BIGINT | 商品 ID | 原始字段转 BIGINT |
| `category_id` | BIGINT | 类目 ID | 原始字段转 BIGINT |
| `category_code` | VARCHAR | 类目层级字符串 | 示例：`electronics.smartphone`；缺失 21,898,171 行（32.44%） |
| `brand` | VARCHAR | 品牌 | 缺失 9,218,235 行（13.66%） |
| `price` | DOUBLE | 事件价格（USD，美元） | 最小 0，最大 2,574.07，中位数 165.77，P99 1,661.12 |
| `user_id` | BIGINT | 用户匿名标识 | 3,696,117 个去重用户 |
| `user_session` | VARCHAR | 会话标识 | 10 行为空；按 `user_session` 分组时形成一个空值会话 |

清洗后新增字段：

| 字段 | 定义 |
|---|---|
| `event_ts` | 去掉 `UTC` 后解析的事件时间戳 |
| `event_date` | `event_ts` 的日期部分 |
| `week_start` | 以周一为起点的周起始日期 |
| `event_hour` | 事件小时 |
| `category_code_clean` | `category_code` 缺失时填 `unknown` |
| `category_l1` | `category_code_clean` 按 `.` 分割后的第一段 |
| `brand_clean` | `brand` 缺失时填 `unknown` |
| `price_band` | 按事件价格分为 `<50`、`50-99`、`100-199`、`200-499`、`500+` |
| `is_zero_price` | `price = 0` 的标记 |
| `has_view` | 会话或用户至少有一个 `view` |
| `has_purchase` | 会话或用户至少有一个 `purchase` |
| `view_then_cart` | 有 `view`、有 `cart`，且 `first_cart >= first_view` |
| `view_cart_purchase` | 有 `view`、`cart`、`purchase`，且 `first_view <= first_cart <= first_purchase` |

## 数据清洗与预处理

当前结果文件由 `00b_fast_setup.sql` 生成。该脚本先把 CSV 转为 Parquet，再建立清洗底表；**不执行全量 `ROW_NUMBER` 精确去重**。另一个脚本 `00_setup_audit.sql` 保留完整审计和去重路径，用于需要比较去重前后结果的场景。

**主口径确定：** 当前主结果采用 `00b_fast_setup.sql` 的“不去重”路径；`00_setup_audit.sql` 仅作为审计对照，未用于主结果。漏斗、留存、RFM 和品牌数据均与 `results/` 中的 CSV 一致。

| 步骤 | 对象与规则 | 处理方式 | 影响 |
|---|---|---|---|
| 1 | `event_time`、`event_type`、各 ID、`category_code`、`brand`、`price` 类型转换 | `event_time` 去掉 `UTC` 后用 `TRY_CAST` 转为时间戳；`event_type` 去空格并转小写；ID 转 BIGINT；`category_code`、`brand` 去空格，空字符串转 NULL；`price` 转 DOUBLE | 无法解析时间 0 行；`price` 为空 0 行 |
| 2 | 事件类型 | 只保留 `view`、`cart`、`purchase` | 非三类事件 0 行，过滤后仍为 67,501,979 行 |
| 3 | 时间与价格 | 删除 `event_ts IS NULL`、`price IS NULL`、`price < 0` | `event_ts` 为空 0 行；`price` 为空 0 行；负价 0 行 |
| 4 | 类目与品牌缺失 | 不删除；`category_code` 填 `unknown`，`brand` 填 `unknown` | `category_code` 填充 21,898,171 行（32.44%）；`brand` 填充 9,218,235 行（13.66%） |
| 5 | 零价格 | 不删除；保留 `price = 0` 事件，设置 `is_zero_price = true` | 188,088 行 |
| 6 | 价格带 | 按 `<50`、`50-99`、`100-199`、`200-499`、`500+` 划分 | 仅新增派生字段，不删行 |
| 7 | 精确重复 | `00b_fast_setup.sql` 不去重；按事件字段检查完全重复 | 100,519 行重复（57,553 组，约 0.15%）；去重路径在 `00_setup_audit.sql` |
| 8 | 空会话 | `user_session` 为空的行保留 | 10 行；形成 1 个空值会话，`session_funnel` 共 13,776,051 行，而 `COUNT(DISTINCT user_session)` 为 13,776,050 |
| 9 | 会话与漏斗标记 | 按 `user_session` 聚合，计算 `first_view`、`first_cart`、`first_purchase`、首个浏览品类/品牌/价格，再生成严格漏斗标记 | 不删行；会话级统计口径见下节 |

**处理类型汇总**

- **删除**：时间、事件类型、价格不合规的数据为 0 行；当前结果未删除任何原始行。
- **填补**：`category_code`、`brand` 缺失值填 `unknown`。
- **保留**：`price = 0` 事件；`user_session` 为空的 10 行；精确重复行（最终结果未去重）。
- **标记**：`is_zero_price`、`price_band`、`event_date`、`week_start`、`category_l1` 及漏斗状态字段。

## 关键指标口径

### 会话与漏斗

| 指标 | 定义 | 分母 |
|---|---|---|
| 会话 | 源数据的 `user_session`；不按超时规则重建会话 | — |
| `all_sessions` | `session_funnel` 的行数 | — |
| `view_sessions` | `has_view = true` 的会话数 | — |
| `cart_sessions` | `view_then_cart = true` 的会话数，要求 `first_view <= first_cart` | — |
| `purchase_sessions` | `view_cart_purchase = true` 的会话数，要求 `first_view <= first_cart <= first_purchase` | — |
| `any_purchase_sessions` | `has_purchase = true` 的会话数 | — |
| `view_to_cart_pct` | `cart_sessions / view_sessions × 100` | `view_sessions` |
| `cart_to_purchase_pct` | `purchase_sessions / cart_sessions × 100` | `cart_sessions` |
| `view_to_purchase_pct` | `purchase_sessions / view_sessions × 100` | `view_sessions` |
| `view_to_any_purchase_pct` | `any_purchase_sessions / view_sessions × 100` | `view_sessions` |

严格漏斗允许同一时间点事件记为通过；不要求 `view`、`cart`、`purchase` 之间严格大于。`any_purchase_sessions` 用于覆盖直接购买或未完成加购流程的会话。

### 价格带、品牌和品类

- **首访价格带**：会话中第一个 `view` 的价格所属价格带，用于 `price_band.csv`、`funnel_by_first_view_price_band`。没有 `view` 的会话标记为 `unknown`，不进入价格带漏斗。
- **首访品类**：会话中第一个 `view` 的 `category_code`，用于 `category.csv`。
- **首访品牌**：会话中第一个 `view` 的 `brand_clean`，用于 `first_view_brand.csv`。
- **品牌事件漏斗**：`brand_event.csv` 以事件为单位统计 `views`、`carts`、`purchases`、`revenue`；不是去重用户数或会话数。
- **同品牌/跨品牌**：比较会话的 `first_view_brand` 与购买事件的 `brand_clean`；同一会话中两者相同计为同品牌，否则计为跨品牌。只统计有 `view` 的会话。
- **no-view 会话**：没有 `view` 但有购买或加购的会话；独立于首访口径，不与首访表混用。

### 留存与复购

| 指标 | 定义 | 分母与窗口 |
|---|---|---|
| 首次活跃日期 | 用户在 2019-11-01 至 2019-11-30 的最早 `event_date` | — |
| D1 留存 | 用户在 `first_date + 1 天` 仍有任意事件 | 该 cohort 的 `new_users`；观察窗截至 2019-11-30 |
| D7 留存 | 用户在 `first_date + 7 天` 仍有任意事件 | 该 cohort 的 `new_users`；观察窗截至 2019-11-30 |
| 留存队列 | `first_date <= 2019-11-23`，保证 D7 有完整观察窗 | `first_date` 是 11 月内首次活跃日期，不是跨月首次活跃 |
| `repeat_buyers` | 首购后至少有一次更晚日期的购买 | 首购日期 `<= 2019-11-23` 的购买用户 |
| `repeat_7d_buyers` | 首购后 7 天内再次购买 | 同上 |
| 复购用户（`buyer_type`） | 11 月内购买天数 `>= 2` | 所有 11 月购买用户 |

**口径差异**：`buyer_type.csv` 的复购率以全部 441,638 名购买用户为分母；`repurchase.csv` 只保留首购日期 `<= 2019-11-23` 的 372,955 名购买用户，以留出 7 日观察窗。两者不可直接比较。

### RFM

- 对象：2019 年 11 月有 `purchase` 事件的用户，共 441,638 人。
- `R`：`recency_days = 2019-11-30 - 最近购买日期`；`r_score = 6 - NTILE(5) OVER (ORDER BY recency_days)`，值越大表示越近。
- `M`：`monetary = SUM(price)`；`m_score = NTILE(5) OVER (ORDER BY monetary)`，值越大表示金额越高。
- `F`：`frequency = COUNT(DISTINCT event_date)`（购买天数，不是购买事件数）；`f_score` 采用绝对分箱：1 天=1、2 天=2、3 天=3、4-5 天=4、6 天及以上=5。
- 主分层采用 R×M，F 只作为画像特征：

| 分层 | 条件 |
|---|---|
| 高价值活跃 | `r_score >= 4` 且 `m_score >= 4` |
| 高价值流失风险 | `r_score <= 2` 且 `m_score >= 4` |
| 低价值活跃 | `r_score >= 4` 且 `m_score <= 2` |
| 低价值沉默 | `r_score <= 2` 且 `m_score <= 2` |
| 中间层 | 其他情况 |

早期版本曾用 `f_score >= 4` 作为分层门槛；因 76.41% 的购买用户 `frequency = 1`，F 等频分箱会把大量一次性购买用户压到低分，最终改为 R×M 主分层、F 绝对分箱画像。当前结果使用最终版本。

### 收入与单位

- 收入口径：`SUM(price)`，只对 `event_type = 'purchase'` 的事件求和；不扣成本、不扣退款、不计算利润。
- 币种/单位：美元（USD）；`price` 为事件级商品价格，收入为购买事件的 `SUM(price)`，不是订单实收金额。
- 所有金额均为数据源 `price` 的直接汇总，未做汇率换算或通胀调整；Kaggle 版本说明曾注明 `Fixed price. Now in USD`。

## 分析方法与流程

```text
2019-Nov.csv
  → 00b_fast_setup.sql（或 00_setup_audit.sql）
      → events_clean / sessions / session_funnel / users / user_funnel
  → 00c_daily_quality.sql
      → 按日期 × 事件类型检查完整性，标记 2019-11-15
  → 01_funnel.sql
      → 整体漏斗、按天、按周、按用户活跃度、首访品类、首访价格带
      → 商品、品类、品牌、价格带事件漏斗
  → 02_retention.sql
      → 日留存、异常日敏感性、用户类型、7 日复购
  → 03_rfm.sql
      → R/M/F 评分、M 分档核对、频次分布、R×M 分层
  → 04_brand.sql
      → 首访品牌漏斗、同品牌/跨品牌成交
  → results/*.csv
```

**工具**

- DuckDB 2.0.1：SQL 执行和聚合
- Python 3.14.6、pandas 3.0.3：Jupyter 中执行 SQL、预览和导出结果
- 正式 notebook：`notebooks/ecommerce_analysis.ipynb`，包含环境连接、SQL 执行、关键查询和结果导出流程。

**方法说明**

- 数据质量检查包括行数、用户数、会话数、事件类型分布、缺失率、价格分布、重复检查，以及“日期 × 事件类型”完整性检查。
- 漏斗同时报告严格顺序漏斗和任意购买会话，避免把直接购买或跨步骤会话直接排除。
- 留存采用 cohort 视角；对 11 月 15 日异常 cohort 做包含/排除敏感性比较。
- RFM 中 R、M 使用五分位；F 使用绝对购买天数。分层规则是经验规则，未做预测模型或效果回测。
- 品牌比较以首访品牌作为归因入口，仅用于描述性对照。

## 数据质量与异常

1. **2019-11-15 purchase 事件为 0。** `qa_zero_event_days` 仅发现该日 `purchase = 0`；同日 `view = 5,737,111`、`cart = 483,305`，前后日期存在购买事件。异常原因未确认，不能直接判断为业务停购。
2. **留存敏感性。** 全量 cohort 为 3,152,198 人，D1 13.57%、D7 7.38%；排除 11 月 15 日 cohort 后为 3,037,211 人，D1 13.00%、D7 7.46%。排除版本在主文中优先使用，全量版本保留在 `retention_sensitivity.csv`。
3. **重复行。** 最终 SQL 路径未做精确去重；按 9 个事件字段检查，100,519 行为重复行（57,553 组，约 0.15%）。`00_setup_audit.sql` 提供 `ROW_NUMBER` 去重版本，当前结果未启用。
4. **空会话。** `user_session` 有 10 行空值，聚合产生 1 个空值会话；`all_sessions` 为 13,776,051，`COUNT(DISTINCT user_session)` 为 13,776,050。当前结果保留该行。
5. **缺失类目和品牌。** `category_code` 缺失 32.44%，`brand` 缺失 13.66%，统一填 `unknown`；`unknown` 是缺失类别，不是真实类目或品牌。
6. **零价格事件。** 188,088 行 `price = 0`，保留并标记；可能影响收入均值、转化率和价格带结论，需结合原始采集规则确认。
7. **no-view 会话未进入首访分析。** 没有 `view` 的会话共 9,283 个、收入 2,073,546.42；这些会话不进入首访品类、首访价格带和首访品牌表。品牌交叉表覆盖 910,937 个 purchase 事件，与全部 916,939 个 purchase 事件相差 6,002 个，差额来自 no-view 会话。

## 主要结论

1. **会话转化损失主要发生在 view→cart，而不是 cart→purchase。** `funnel_overall.csv`：13,776,051 个会话中，view 13,766,768，严格 purchase 636,045；view→cart 12.57%，cart→purchase 36.76%，view→purchase 4.62%。另有 773,214 个会话存在任意购买，view→any purchase 5.62%；与严格 purchase 相差 137,169 个会话（占任意购买会话的 17.74%），直接购买或未按严格顺序成交的会话不能忽略。建议优先拆解 view→cart 的品类、价格带和品牌差异。

2. **高客单价价格带贡献主要收入，但转化率最高的不是最高价格带。** `price_band.csv`：500+ 价格带 2,519,663 个首访会话，收入 139,778,775.29（首访会话收入的 51.18%），view→purchase 4.55%；100-199 价格带 view→purchase 5.57%，200-499 为 4.66%，50-99 为 3.85%。高价格带的分析重点是客单价和复购，中价格带的重点是转化效率。该表使用首个浏览价格，不是购物车价格。

3. **首访品类以电子类为主，`unknown` 类目占比过高。** `category.csv`：`electronics.smartphone` 3,927,722 个首访会话（28.53%），购买会话 272,059，收入 172,091,280.74（63.01%），view→purchase 6.93%；`unknown` 4,368,302 个会话（31.73%），购买会话 157,819，收入 32,571,024.48（11.93%），view→purchase 3.61%。`unknown` 只能作为缺失类别，不能解释为真实品类；结论应建立在先处理或单独报告缺失的前提下。

4. **品牌收入集中在少数品牌；首访品牌与购买品牌多数一致，但跨品牌成交仍占 16.37%。** `brand_event.csv`：Apple 购买事件 166,076，收入 127,517,333.01；Samsung 200,036，收入 54,874,595.85；Xiaomi 68,431，收入 11,292,658.20。`first_view_brand.csv`：Apple 首访会话 1,777,975、购买会话 138,307、购买会话占比 7.78%、收入 122,305,172.33；Samsung 首访会话 1,907,801、购买会话 166,847、占比 8.75%、收入 55,168,703.08。`brand_cross.csv`：同品牌 688,571 次购买事件、收入 228,413,638.38（83.63%），跨品牌 222,366 次、收入 44,707,705.70（16.37%）。首访品牌可作为描述性归因入口，但不能据此判断因果或品牌忠诚度。

5. **留存结果受 11 月 15 日购买事件缺失影响；应使用排除异常日的敏感性口径。** 首访日期 `<= 2019-11-23` 的用户：全量 3,152,198 人，D1 13.57%、D7 7.38%；排除 11 月 15 日 cohort 后 3,037,211 人，D1 13.00%、D7 7.46%。`qa_daily_event_mix` 显示 11 月 15 日 purchase 事件 0；`qa_zero_event_days.csv` 保留该异常记录。D1/D7 是任意活跃留存，不是购买留存。

6. **首购后 7 日复购率 17.51%，全月复购口径为 26.10%。** `repurchase.csv`：首购日期 `<= 2019-11-23` 的购买用户 372,955 人，后续复购 97,344 人（26.10%），7 日内复购 65,287 人（17.51%）。`buyer_type.csv`：按 11 月内购买天数 `>= 2` 计，复购用户 104,196 人（占全部 441,638 名购买用户的 23.59%），贡献收入 152,674,101.19（55.48%）。两组分母不同，不能直接比较；7 日复购用于短期召回，全月复购用于整体价值判断。

7. **R×M 分层显示收入集中于高价值用户，高价值流失风险层是优先召回对象。** `rfm_segments.csv`：高价值活跃 77,713 人（17.60%），收入 131,013,324.40（47.61%）；高价值流失风险 60,836 人（13.78%），收入 65,023,249.15（23.63%）。两层合计 138,549 人（31.38%），贡献 196,036,573.55（71.24%）；低价值活跃与低价值沉默合计 146,084 人（33.08%），收入 12,558,568.45（4.56%）。建议优先围绕高价值流失风险层设计召回，但预算和动作仍需结合成本数据评估。

8. **购买频次高度集中，F 不适合作为主分层门槛。** `rfm_frequency.csv` 显示 337,442 名购买用户（76.41%）在 11 月只有 1 个购买日。用 F 作为等频门槛会把“购买 1 天但金额高”的用户压到低分，因此最终采用 R×M 主分层，F 仅作画像；该结论是口径选择，不代表 F 无业务价值。

## 图表

图表由 `scripts/make_charts.py` 从 `results/*.csv` 生成，输出到 `output/`。本项目的六张主图使用 Python/Matplotlib 绘制，不需要 BI 工具，便于复现和版本管理；如果后续要交互式看板，可再用 FineBI/Power BI 读取同一批结果表。

若 `python` 指向 Microsoft Store 占位程序或该解释器缺少 Matplotlib，请改用已安装依赖的 Python 解释器（本机可用 `D:\\Anaconda\\python.exe`）；脚本会自动把 Matplotlib 缓存放到项目内的 `.mplconfig/`。

| 图表 | 文件 | 输入 | 内容 |
|---|---|---|---|
| 整体漏斗 | `output/01_funnel.png` | `results/funnel_overall.csv` | 会话级 strict purchase 与 any purchase 对比 |
| 价格带 | `output/02_price_band.png` | `results/price_band.csv` | 各价格带会话份额、收入份额与转化率 |
| 首访品类 | `output/03_category.png` | `results/category.csv` | 收入 Top 10 品类及浏览→购买转化 |
| D1/D7 留存 | `output/04_retention.png` | `results/retention_daily.csv` | 按首次活跃日期的留存走势；11/15 异常日单独标记 |
| R×M 分层 | `output/05_rfm_segments.png` | `results/rfm_segments.csv` | 各分层用户份额与收入份额 |
| 同品牌/跨品牌 | `output/06_brand_cross.png` | `results/brand_cross.csv` | 购买事件与收入的同品牌/跨品牌构成 |

### 主图

**整体转化漏斗**

<img src="output/01_funnel.png" alt="整体转化漏斗：会话级" width="760">

**首访价格带**

<img src="output/02_price_band.png" alt="首访价格带：会话份额、收入份额与转化率" width="760">

**首访品类 Top 10**

<img src="output/03_category.png" alt="首访品类 Top 10" width="760">

**新用户 D1/D7 留存**

<img src="output/04_retention.png" alt="新用户 D1/D7 留存" width="760">

**R×M 分层**

<img src="output/05_rfm_segments.png" alt="R×M 分层用户份额与收入份额" width="760">

**同品牌 vs 跨品牌成交**

<img src="output/06_brand_cross.png" alt="同品牌 vs 跨品牌成交结构" width="760">

## 局限与风险

- **单月观察窗。** 数据仅覆盖 2019 年 11 月，无法估计跨月留存、长期 LTV 或年度季节性；RFM 和复购均为月内视角。
- **11 月 15 日购买事件缺失。** `purchase` 事件为 0，原因未确认；若原始采集缺失，排除该日 cohort 只能做敏感性校正，不能恢复真实购买行为。
- **去重版本已确定。** 主结果来自 `00b_fast_setup.sql`，不执行精确去重；检测到 100,519 行精确重复（约 0.15%）。`00_setup_audit.sql` 的精确去重路径作为审计对照保留，不参与当前主结果；重复行影响已在数据质量部分披露。
- **空会话处理。** `user_session` 为空的 10 行形成 1 个空值会话；该会话进入 `all_sessions`，使会话总数与 `COUNT(DISTINCT user_session)` 相差 1。影响很小，但应在口径说明中保留。
- **缺失类目和品牌。** `category_code` 缺失 32.44%、`brand` 缺失 13.66%；`unknown` 不能解释为真实品类/品牌，相关排名和占比只能作为“已知部分”的参考。
- **零价格事件。** 188,088 行 `price = 0` 被保留。若这些事件是赠品、异常或采集错误，金额和转化指标会受影响；当前未做剔除或替换。
- **归因限制。** 首访品牌、首访品类、首访价格带都是单一触点归因，未覆盖多设备、多会话和跨品牌浏览路径；同品牌收入占比不等于品牌忠诚度或广告效果。
- **相关性而非因果。** 项目没有随机化、对照组或时间断点设计；价格带、品牌、品类的差异不能解释为因果影响。
- **收入口径有限。** 收入为 `SUM(price)`（美元），未扣除退款、成本、运费和折扣；不是订单实收金额。
- **会话定义来自源数据。** `user_session` 不做超时切分；跨午夜会话会影响“按天漏斗”和“按事件日期检查”的差异，引用日粒度指标时需区分 `session_start` 日期和 `event_date`。
- **RFM 规则为经验阈值。** R/M 采用五分位，F 采用绝对分箱；分层边界受当月分布影响，没有做跨月稳定性检验。

## 项目结构

```text
ecommerce-retention/
├── data/                       # 原始 CSV、中间 Parquet 与 DuckDB（不提交）
├── sql/
│   ├── 00_setup_audit.sql      # 完整审计路径：缺失/重复检查 + 精确去重
│   ├── 00b_fast_setup.sql      # 当前结果使用：CSV→Parquet→清洗底表，不去重
│   ├── 00c_daily_quality.sql   # 日期×事件完整性检查、异常日清单
│   ├── 01_funnel.sql           # 整体/按天/按周/价格带/品类/品牌/用户漏斗
│   ├── 02_retention.sql        # 留存、敏感性、复购、7 日复购
│   ├── 03_rfm.sql              # RFM 评分、M 分档核对、R×M 分层
│   └── 04_brand.sql            # 首访品牌、同品牌/跨品牌成交
├── results/
│   ├── funnel_overall.csv
│   ├── funnel_daily.csv
│   ├── price_band.csv
│   ├── category.csv
│   ├── brand_event.csv
│   ├── first_view_brand.csv
│   ├── brand_cross.csv
│   ├── retention_daily.csv
│   ├── retention_sensitivity.csv
│   ├── buyer_type.csv
│   ├── repurchase.csv
│   ├── rfm_segments.csv
│   ├── rfm_score_check.csv
│   └── rfm_frequency.csv
├── notebooks/
│   └── ecommerce_analysis.ipynb  # 正式分析 notebook
├── scripts/
│   └── make_charts.py            # 从 results/*.csv 生成 6 张主图
├── output/                       # 6 张主图（PNG），可由 make_charts.py 重建
│   ├── 01_funnel.png
│   ├── 02_price_band.png
│   ├── 03_category.png
│   ├── 04_retention.png
│   ├── 05_rfm_segments.png
│   └── 06_brand_cross.png
├── requirements.txt              # Python 依赖
├── .gitignore                    # 排除原始数据、DuckDB、Parquet 与 notebook 检查点
└── README.md
```

`results/` 下共 14 个 CSV，均由最终 SQL 执行后导出。整理后的 notebook 位于 `notebooks/ecommerce_analysis.ipynb`，包含连接、SQL 执行、关键查询和结果导出流程；原始 CSV 与 DuckDB 数据库文件不随仓库提交。

## 复现方式

### 环境

- Python 3.14.6
- DuckDB 2.0.1
- pandas 3.0.3
- numpy、pyarrow（Parquet 读写与图表计算）
- Matplotlib（生成图表）
- Windows 环境下使用 Jupyter Notebook 执行

安装依赖：

```bash
python -m pip install -r requirements.txt
```

首次运行前创建数据目录，并把原始文件放到 `data/2019-Nov.csv`：

```bash
mkdir data
```

### 输入与输出

| 路径 | 用途 |
|---|---|
| `data/2019-Nov.csv` | 原始 CSV；从 Kaggle 下载后放入此路径 |
| `data/events_2019_11.parquet` | 中间 Parquet 文件 |
| `data/ecommerce.duckdb` | DuckDB 数据库；notebook 当前指向本机已有库，可用 `ECOMMERCE_DB` 覆盖 |
| `results/*.csv` | 最终结果导出 |

> SQL 使用项目内相对路径，需在项目根目录执行；notebook 会自动切换到项目根目录。若使用已有 DuckDB，可将 `ECOMMERCE_DB` 指向现有文件。

### 运行顺序

1. 运行 `sql/00b_fast_setup.sql`（当前结果路径）或 `sql/00_setup_audit.sql`（去重审计路径）。
2. 运行 `sql/00c_daily_quality.sql`。
3. 运行 `sql/01_funnel.sql`。
4. 运行 `sql/02_retention.sql`。
5. 运行 `sql/03_rfm.sql`。
6. 运行 `sql/04_brand.sql`。
7. 从数据库导出 `results/` 下的结果表。
8. 生成图表：`python scripts/make_charts.py`。

在 notebook 中可参考以下方式执行：

```python
from pathlib import Path
import duckdb

con = duckdb.connect("data/ecommerce.duckdb")

for name in [
    "00c_daily_quality.sql",
    "01_funnel.sql",
    "02_retention.sql",
    "03_rfm.sql",
    "04_brand.sql",
]:
    con.execute(Path("sql", name).read_text(encoding="utf-8"))
```

若需要从头复现，先运行 `00b_fast_setup.sql`。该脚本会把 CSV 转为 Parquet；用户当前的本地数据文件约 9.0 GB，转换需要较长时间和足够磁盘空间。运行后，`results/` 下的文件会被覆盖。

**输出校验**

- 行数、事件类型和价格统计可对照 `qa_overview`、`qa_event_mix`、`qa_price`、`qa_clean_overview`。
- 漏斗可核对 `funnel_overall.csv`；留存可核对 `retention_sensitivity.csv`；复购可核对 `repurchase.csv`；分层可核对 `rfm_segments.csv`。


