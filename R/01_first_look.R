# =============================================================================
# 01_first_look.R
# Market Microstructure group project: first look at the order book / trade data
#
# What this script does (it reproduces what we showed in the proposal deck):
#   1. Data inventory: which tables and days exist, which are missing
#   2. Collector stability: restarts and disconnects per day (-> baseline choice)
#   3. Trades on the hack day (29 Oct 2026): activity per exchange and pair
#   4. Slide 7: ETH/USDT turnover on Binance, 29 Oct vs. the 27-28 Oct average
#   5. Cross-section: how much more was traded on 29 Oct, per exchange and pair
#
# Input : the folder "MM Project Data" (parquet, one folder per table and day,
#         e.g. trades/date=2026-10-29/part-0.parquet). The data is NOT in the repo.
# Output: tables printed to the console, figures in ./figures
#
# Packages: install.packages(c("arrow", "dplyr", "tidyr", "ggplot2"))
# Usage   : set the path below (or the environment variable MM_DATA_DIR) and
#           run the script from the repository root.
# =============================================================================

library(arrow)
library(dplyr)
library(tidyr)
library(ggplot2)

# ---- 0. Settings ------------------------------------------------------------

data_dir <- path.expand(Sys.getenv("MM_DATA_DIR", unset = "~/Desktop/MM Project Data"))
fig_dir  <- "figures"
dir.create(fig_dir, showWarnings = FALSE)

event_day     <- as.Date("2026-10-29")
baseline_days <- as.Date(c("2026-10-27", "2026-10-28"))  # clean weekdays right before the event
hack_start    <- 20 + 5 / 60                              # 20:05 UTC, as hours (press reports)

# colours used in the deck
col_rust <- "#B5432C"
col_blue <- "#255B8C"

open_table <- function(name) {
  # partitioning = NULL: the files already contain a `date` column
  arrow::open_dataset(file.path(data_dir, name), partitioning = NULL)
}
slot_label <- function(slot) sprintf("%02d:%02d", (slot * 10) %/% 60, (slot * 10) %% 60)

# ---- 1. Data inventory ------------------------------------------------------

files <- list.files(data_dir, pattern = "part-0\\.parquet$", recursive = TRUE, full.names = TRUE)
inventory <- tibble(file = files) |>
  mutate(
    table = basename(dirname(dirname(file))),
    date  = as.Date(sub(".*date=([0-9-]+).*", "\\1", file)),
    mb    = file.size(file) / 1e6
  )

inventory |>
  group_by(table) |>
  summarise(days = n(), first = min(date), last = max(date), total_mb = round(sum(mb)), .groups = "drop") |>
  print()

# days without an order book file
all_days   <- seq(min(inventory$date), max(inventory$date), by = "day")
book_days  <- inventory$date[inventory$table == "book_updates"]
cat("Days without book_updates:", format(all_days[!all_days %in% book_days]), "\n\n")

# ---- 2. Collector stability -------------------------------------------------
# The collector logs every run (process start) and every connection event.

runs <- open_table("runs") |> select(id, date) |> collect()
runs_per_day <- runs |> group_by(date) |> summarise(runs = n_distinct(id), .groups = "drop")
print(runs_per_day, n = Inf)  # 25-26 Oct: dozens of restarts

disconnects <- open_table("connection_events") |>
  select(exchange, event, date) |>
  collect() |>
  filter(event == "disconnected") |>
  count(date, exchange, name = "disconnects")

p_disc <- ggplot(disconnects, aes(date, disconnects, fill = exchange)) +
  geom_col() +
  geom_vline(xintercept = event_day, linetype = "dashed") +
  labs(title = "Collector disconnects per day",
       subtitle = "25-26 Oct are unstable and excluded from the baseline; dashed line = hack day",
       x = NULL, y = "disconnect events", fill = NULL) +
  theme_minimal(base_size = 13)
ggsave(file.path(fig_dir, "01_disconnects_per_day.png"), p_disc, width = 9, height = 4.5, dpi = 150)

# ---- 3. Trades: load 27-29 Oct ----------------------------------------------
# All exchanges and pairs, only the columns we need. price and qty are stored
# as text, so they are converted to numbers before collecting (saves memory).

ms <- function(d) as.numeric(as.POSIXct(d, tz = "UTC")) * 1000
trades <- open_table("trades") |>
  select(exchange, symbol, ts_exchange, price, qty, side) |>
  filter(ts_exchange >= ms("2026-10-27"), ts_exchange < ms("2026-10-30")) |>
  mutate(price = as.numeric(price), qty = as.numeric(qty)) |>
  collect()

trades <- trades |>
  mutate(
    ts_exchange = as.numeric(ts_exchange),     # int64 -> double, so %/% and %% are safe
    day    = as.Date(as.POSIXct(ts_exchange / 1000, origin = "1970-01-01", tz = "UTC")),
    slot   = (ts_exchange %/% 600000) %% 144,   # 10-minute bin of the UTC day, 0..143
    usd    = price * qty,
    signed = if_else(side == "buy", usd, -usd)  # taker side: buy = +, sell = -
  )

# hack-day overview per exchange and pair (taker side comes with the data)
trades |>
  filter(day == event_day) |>
  group_by(exchange, symbol) |>
  summarise(trades = n(), turnover_usd_m = round(sum(usd) / 1e6, 1),
            share_buy = round(mean(side == "buy"), 3), .groups = "drop") |>
  arrange(desc(turnover_usd_m)) |>
  print(n = Inf)

# ---- 4. Slide 7: ETH/USDT on Binance, 10-minute bins ------------------------

slots <- trades |>
  group_by(exchange, symbol, day, slot) |>
  summarise(n = n(), usd_m = sum(usd) / 1e6, imb_m = sum(signed) / 1e6,
            px_mean = mean(price), px_low = min(price), .groups = "drop") |>
  complete(nesting(exchange, symbol), day, slot = 0:143,
           fill = list(n = 0, usd_m = 0, imb_m = 0))   # empty bins count as zero

baseline <- slots |>
  filter(day %in% baseline_days) |>
  group_by(exchange, symbol, slot) |>
  summarise(base_usd_m = mean(usd_m), base_n = mean(n), .groups = "drop")

hack <- slots |>
  filter(day == event_day) |>
  left_join(baseline, by = c("exchange", "symbol", "slot")) |>
  mutate(ratio = usd_m / base_usd_m)

eth <- hack |> filter(exchange == "binance", symbol == "ETH/USDT")

# key numbers quoted on the slide
peak <- eth |> slice_max(usd_m, n = 1)
cat(sprintf("\nPeak bin %s UTC: $%.1fM traded vs. $%.1fM baseline (%.0fx)\n",
            slot_label(peak$slot), peak$usd_m, peak$base_usd_m, peak$ratio))

ref <- eth |> filter(slot == 119)                       # 19:50-20:00 UTC, just before the reported start
low <- eth |> slice_min(px_low, n = 1)
cat(sprintf("Price: %.0f (mean 19:50 bin) -> low %.0f in bin %s (%.1f%%)\n",
            ref$px_mean, low$px_low, slot_label(low$slot), 100 * (low$px_low / ref$px_mean - 1)))
cat(sprintf("Bin 19:50 UTC: $%.1fM vs. $%.1fM baseline (%.1fx), net taker flow $%.1fM\n",
            ref$usd_m, ref$base_usd_m, ref$ratio, ref$imb_m))

p_eth <- eth |>
  filter(slot >= 108) |>                                # 18:00 UTC onwards
  mutate(hour = (slot + 0.5) / 6) |>
  ggplot(aes(hour)) +
  geom_col(aes(y = usd_m, fill = "29 Oct"), width = 0.14) +
  geom_line(aes(y = base_usd_m, colour = "27-28 Oct average"), linewidth = 1) +
  geom_vline(xintercept = hack_start, linetype = "dashed") +
  annotate("text", x = hack_start + 0.1, y = Inf, label = "Hack starts 20:05 UTC",
           hjust = 0, vjust = 1.5, fontface = "bold", size = 4) +
  scale_fill_manual(values = c("29 Oct" = col_rust), name = NULL) +
  scale_colour_manual(values = c("27-28 Oct average" = col_blue), name = NULL) +
  scale_x_continuous(breaks = 18:23, labels = sprintf("%02d:00", 18:23)) +
  labs(title = "Binance ETH/USDT: turnover per 10 minutes",
       subtitle = "Baseline = same bin averaged over 27 and 28 Oct",
       x = "UTC", y = "$ million") +
  theme_minimal(base_size = 13) +
  theme(legend.position = "top")
ggsave(file.path(fig_dir, "02_eth_usdt_turnover.png"), p_eth, width = 9, height = 5, dpi = 150)

# ---- 5. Cross-section: hack day vs. baseline, all exchanges and pairs --------

daily <- slots |>
  group_by(exchange, symbol, day) |>
  summarise(usd_m = sum(usd_m), .groups = "drop")

multiple <- daily |>
  group_by(exchange, symbol) |>
  summarise(
    baseline_usd_m = mean(usd_m[day %in% baseline_days]),
    hack_usd_m     = usd_m[day == event_day],
    multiple       = hack_usd_m / baseline_usd_m,
    .groups = "drop"
  ) |>
  arrange(desc(multiple))
print(multiple, n = Inf)

p_mult <- multiple |>
  mutate(pair = paste(exchange, symbol)) |>
  ggplot(aes(reorder(pair, multiple), multiple)) +
  geom_col(fill = col_blue) +
  geom_hline(yintercept = 1, linetype = "dashed") +
  coord_flip() +
  labs(title = "Daily turnover on 29 Oct relative to the 27-28 Oct average",
       x = NULL, y = "multiple of baseline turnover") +
  theme_minimal(base_size = 13)
ggsave(file.path(fig_dir, "03_turnover_multiple.png"), p_mult, width = 9, height = 5.5, dpi = 150)

# ---- Next steps -------------------------------------------------------------
# The order book (book_updates) is too large to load as it is (300-790 MB per day,
# bids/asks stored as JSON text). Next script: condense it to a 1-second panel
# (best bid/ask, spread, depth, weighted spread s(q)) and then estimate
# spreads, price impact (lambda, beta, gamma) and VPIN on that panel.
