import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
os.environ.setdefault("MPLCONFIGDIR", str(ROOT / ".mplconfig"))
(ROOT / ".mplconfig").mkdir(parents=True, exist_ok=True)

import matplotlib

matplotlib.use("Agg")

import matplotlib.dates as mdates
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
from matplotlib.ticker import FuncFormatter

RESULTS = ROOT / "results"
OUT = ROOT / "output"
OUT.mkdir(parents=True, exist_ok=True)

plt.rcParams.update(
    {
        "font.sans-serif": ["Microsoft YaHei", "SimHei", "DejaVu Sans"],
        "axes.unicode_minus": False,
        "figure.facecolor": "white",
        "axes.facecolor": "white",
        "axes.edgecolor": "#BFBFBF",
        "axes.linewidth": 0.8,
        "axes.titlesize": 15,
        "axes.titleweight": "bold",
        "axes.labelsize": 10.5,
        "xtick.labelsize": 9.5,
        "ytick.labelsize": 9.5,
        "legend.fontsize": 9.5,
        "figure.dpi": 140,
        "savefig.dpi": 200,
    }
)

NAVY = "#1F3864"
BLUE = "#2E75B6"
LIGHT = "#BDD7EE"
ORANGE = "#C55A11"
PALE_ORANGE = "#F4B183"
GRAY = "#7F7F7F"
GRID = "#D9D9D9"


def save(fig, name: str) -> None:
    fig.savefig(OUT / name, bbox_inches="tight", facecolor="white")
    plt.close(fig)
    print(f"saved: {OUT / name}")


def style(ax, grid_axis: str = "x") -> None:
    for side in ("top", "right"):
        ax.spines[side].set_visible(False)
    ax.grid(axis=grid_axis, color=GRID, linewidth=0.7, alpha=0.75)
    ax.set_axisbelow(True)


def chart_funnel() -> None:
    d = pd.read_csv(RESULTS / "funnel_overall.csv").iloc[0]
    names = ["全部会话", "浏览", "加购", "购买（严格路径）", "任意购买"]
    values = [
        d["all_sessions"],
        d["view_sessions"],
        d["cart_sessions"],
        d["purchase_sessions"],
        d["any_purchase_sessions"],
    ]
    colors = [NAVY, BLUE, "#4472C4", ORANGE, "#ED7D31"]

    fig, ax = plt.subplots(figsize=(10.5, 5.6))
    y = np.arange(len(names))
    ax.barh(y, values, color=colors, height=0.58)
    ax.set_yticks(y, names)
    ax.invert_yaxis()
    ax.set_xlim(0, max(values) * 1.24)
    for i, value in enumerate(values):
        ax.text(
            value + max(values) * 0.012,
            i,
            f"{value:,.0f}",
            va="center",
            ha="left",
            fontsize=10,
            color="#333333",
        )
    ax.xaxis.set_major_formatter(FuncFormatter(lambda x, _: f"{x / 1e6:.0f}M"))
    ax.set_xlabel("会话数")
    ax.set_title("整体转化漏斗：会话级（2019 年 11 月）", loc="left", color=NAVY)
    style(ax)
    fig.text(
        0.01,
        -0.03,
        "环节转化：浏览→加购 12.57% ｜ 加购→购买 36.76% ｜ 浏览→任意购买 5.62%；"
        "严格 purchase 不包含 no-view 会话。",
        fontsize=9,
        color=GRAY,
    )
    save(fig, "01_funnel.png")


def chart_price_band() -> None:
    d = pd.read_csv(RESULTS / "price_band.csv")
    order = ["<50", "50-99", "100-199", "200-499", "500+"]
    d = d.set_index("price_band").reindex(order).reset_index()
    d["session_share"] = 100 * d["sessions"] / d["sessions"].sum()
    d["revenue_share"] = 100 * d["session_revenue"] / d["session_revenue"].sum()

    fig, ax = plt.subplots(figsize=(10.5, 5.6))
    x = np.arange(len(d))
    ax.bar(x - 0.18, d["session_share"], width=0.36, color=LIGHT, label="会话份额")
    ax.bar(x + 0.18, d["revenue_share"], width=0.36, color=NAVY, label="收入份额")
    ax.set_xticks(x, d["price_band"])
    ax.set_ylabel("份额（%）")
    ax.set_ylim(0, 60)
    ax.set_title("首访价格带：会话份额、收入份额与转化率", loc="left", color=NAVY)

    ax2 = ax.twinx()
    ax2.plot(
        x,
        d["view_to_purchase_pct"],
        color=ORANGE,
        marker="o",
        linewidth=2,
        label="浏览→购买转化率",
    )
    ax2.set_ylabel("浏览→购买转化率（%）")
    ax2.set_ylim(0, 7)

    for i in x:
        ax.text(
            i - 0.18,
            d.loc[i, "session_share"] + 0.8,
            f"{d.loc[i, 'session_share']:.1f}%",
            ha="center",
            va="bottom",
            fontsize=8.5,
            color="#333333",
        )
        ax.text(
            i + 0.18,
            d.loc[i, "revenue_share"] + 0.8,
            f"{d.loc[i, 'revenue_share']:.1f}%",
            ha="center",
            va="bottom",
            fontsize=8.5,
            color="#333333",
        )
        ax2.annotate(
            f"{d.loc[i, 'view_to_purchase_pct']:.2f}%",
            (i, d.loc[i, "view_to_purchase_pct"]),
            xytext=(0, 8),
            textcoords="offset points",
            ha="center",
            fontsize=8.5,
            color=ORANGE,
        )

    h1, l1 = ax.get_legend_handles_labels()
    h2, l2 = ax2.get_legend_handles_labels()
    ax.legend(h1 + h2, l1 + l2, loc="upper left", frameon=False, ncol=1)
    ax.set_xlabel("首个浏览商品的价格带（美元）")
    style(ax)
    ax2.spines["top"].set_visible(False)
    fig.text(
        0.01,
        -0.03,
        "500+ 档贡献 51.18% 收入、占 18.30% 会话；100-199 档转化率最高（5.57%）。"
        "价格带按首访价格划分。",
        fontsize=9,
        color=GRAY,
    )
    save(fig, "02_price_band.png")


def chart_category() -> None:
    d = (
        pd.read_csv(RESULTS / "category.csv")
        .sort_values("session_revenue", ascending=False)
        .head(10)
        .sort_values("session_revenue")
    )
    labels = [c if c != "unknown" else "unknown（未分类）" for c in d["category"]]
    colors = [ORANGE if c == "unknown" else NAVY for c in d["category"]]
    rev_m = d["session_revenue"] / 1e6

    fig, ax = plt.subplots(figsize=(10.5, 6.4))
    ax.barh(labels, rev_m, color=colors, height=0.62)
    ax.set_xlim(0, rev_m.max() * 1.38)
    for y, rev, conv in zip(range(len(d)), rev_m, d["view_to_purchase_pct"]):
        ax.text(
            rev + rev_m.max() * 0.015,
            y,
            f"{rev:,.1f}M ｜ {conv:.2f}%",
            va="center",
            ha="left",
            fontsize=9,
            color="#333333",
        )
    ax.set_xlabel("首访会话收入（百万美元）")
    ax.set_title("首访品类 Top 10：收入与浏览→购买转化", loc="left", color=NAVY)
    style(ax)
    fig.text(
        0.01,
        -0.015,
        "收入为 session_revenue；橙色 unknown 为缺失类目，不代表真实品类。右侧数字为浏览→购买会话转化率。",
        fontsize=9,
        color=GRAY,
    )
    save(fig, "03_category.png")


def chart_retention() -> None:
    d = pd.read_csv(RESULTS / "retention_daily.csv", parse_dates=["cohort_date"])
    anomaly = d[d["cohort_date"] == pd.Timestamp("2019-11-15")]
    main = d[d["cohort_date"] != pd.Timestamp("2019-11-15")]

    fig, ax = plt.subplots(figsize=(10.5, 5.4))
    ax.plot(
        main["cohort_date"],
        main["d1_retention_pct"],
        color=NAVY,
        marker="o",
        markersize=3.5,
        linewidth=2,
        label="D1 留存",
    )
    ax.plot(
        main["cohort_date"],
        main["d7_retention_pct"],
        color=BLUE,
        marker="o",
        markersize=3.5,
        linewidth=2,
        label="D7 留存",
    )
    if not anomaly.empty:
        ax.scatter(
            anomaly["cohort_date"],
            anomaly["d1_retention_pct"],
            facecolors="none",
            edgecolors=ORANGE,
            s=45,
            linewidths=1.5,
            label="11/15 异常日（不纳入主结果）",
            zorder=5,
        )
        ax.scatter(
            anomaly["cohort_date"],
            anomaly["d7_retention_pct"],
            facecolors="none",
            edgecolors=ORANGE,
            s=45,
            linewidths=1.5,
            zorder=5,
        )
        ax.axvline(pd.Timestamp("2019-11-15"), color=GRID, linestyle="--", linewidth=1)
        ax.annotate(
            "11/15 purchase=0；该 cohort 排除",
            xy=(pd.Timestamp("2019-11-15"), anomaly["d1_retention_pct"].iloc[0]),
            xytext=(pd.Timestamp("2019-11-06"), 29.5),
            ha="left",
            va="top",
            fontsize=8.5,
            color=ORANGE,
            arrowprops=dict(arrowstyle="-", color=ORANGE, linewidth=0.8),
        )

    ax.set_ylabel("留存率（%）")
    ax.set_xlabel("首次活跃日期（cohort）")
    ax.set_title("新用户 D1 / D7 留存：按首次活跃日期", loc="left", color=NAVY)
    ax.xaxis.set_major_locator(mdates.DayLocator(interval=2))
    ax.xaxis.set_major_formatter(mdates.DateFormatter("%m-%d"))
    ax.set_ylim(0, 32)
    ax.legend(
        loc="upper center",
        bbox_to_anchor=(0.5, -0.18),
        frameon=False,
        ncol=3,
        fontsize=9,
    )
    style(ax)
    fig.subplots_adjust(bottom=0.30)
    fig.text(
        0.01,
        0.02,
        "留存为任意活跃留存，不是购买留存；11/15 为异常日，主结果排除该 cohort。"
        "全量 vs 排除汇总：D1 13.57%→13.00%，D7 7.38%→7.46%。",
        fontsize=9,
        color=GRAY,
    )
    save(fig, "04_retention.png")


def chart_rfm() -> None:
    d = pd.read_csv(RESULTS / "rfm_segments.csv").sort_values("revenue_share_pct")
    fig, ax = plt.subplots(figsize=(10.5, 5.4))
    y = np.arange(len(d))
    ax.barh(y - 0.18, d["user_share_pct"], height=0.36, color=LIGHT, label="用户份额")
    ax.barh(y + 0.18, d["revenue_share_pct"], height=0.36, color=NAVY, label="收入份额")
    ax.set_yticks(y, d["segment"])
    ax.set_xlim(0, 62)
    for i, (user_share, rev_share) in enumerate(
        zip(d["user_share_pct"], d["revenue_share_pct"])
    ):
        ax.text(user_share + 0.8, i - 0.18, f"{user_share:.1f}%", va="center", fontsize=8.5)
        ax.text(rev_share + 0.8, i + 0.18, f"{rev_share:.1f}%", va="center", fontsize=8.5)
    ax.set_xlabel("占全部购买用户 / 收入的比例（%）")
    ax.set_title("R×M 分层：用户份额与收入份额", loc="left", color=NAVY)
    ax.legend(loc="lower right", frameon=False, ncol=2)
    style(ax)
    fig.text(
        0.01,
        -0.03,
        "R/M 为五分位，F 仅作画像；高价值活跃与高价值流失风险合计 31.38% 用户、71.24% 收入。",
        fontsize=9,
        color=GRAY,
    )
    save(fig, "05_rfm_segments.png")


def chart_brand() -> None:
    d = pd.read_csv(RESULTS / "brand_cross.csv").set_index("pattern")
    same = d.loc["同品牌"]
    cross = d.loc["跨品牌"]
    event_total = same["purchase_events"] + cross["purchase_events"]
    revenue_total = same["revenue"] + cross["revenue"]
    event_share = [
        100 * same["purchase_events"] / event_total,
        100 * cross["purchase_events"] / event_total,
    ]
    revenue_share = [
        100 * same["revenue"] / revenue_total,
        100 * cross["revenue"] / revenue_total,
    ]

    fig, ax = plt.subplots(figsize=(10.5, 4.8))
    y = [0, 1]
    labels = ["购买事件", "收入"]
    widths_same = [event_share[0], revenue_share[0]]
    widths_cross = [event_share[1], revenue_share[1]]
    ax.barh(y, widths_same, color=NAVY, height=0.5, label="同品牌")
    ax.barh(y, widths_cross, left=widths_same, color=ORANGE, height=0.5, label="跨品牌")
    ax.set_yticks(y, labels)
    ax.set_xlim(0, 100)
    ax.xaxis.set_major_formatter(FuncFormatter(lambda value, _: f"{value:.0f}%"))
    for i, (a, b) in enumerate(zip(widths_same, widths_cross)):
        ax.text(a / 2, i, f"{a:.1f}%", ha="center", va="center", color="white", fontsize=11, weight="bold")
        ax.text(a + b / 2, i, f"{b:.1f}%", ha="center", va="center", color="white", fontsize=11, weight="bold")
    ax.set_title("同品牌 vs 跨品牌成交结构", loc="left", color=NAVY)
    ax.legend(loc="upper center", bbox_to_anchor=(0.5, -0.12), frameon=False, ncol=2)
    style(ax)
    fig.text(
        0.01,
        0.01,
        "同品牌 688,571 笔 / 228.4M 美元；跨品牌 222,366 笔 / 44.7M 美元。"
        "覆盖 910,937 笔 purchase 事件，不含 6,002 笔 no-view 事件。",
        fontsize=8.5,
        color=GRAY,
    )
    save(fig, "06_brand_cross.png")


if __name__ == "__main__":
    chart_funnel()
    chart_price_band()
    chart_category()
    chart_retention()
    chart_rfm()
    chart_brand()
