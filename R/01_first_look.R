# =============================================================================
# 01_first_look.R  (version for the CryptoHFTData vendor data)
# Market Microstructure group project: first look at the trades data
#
# Storyline: Binance hack on Thu 29 Oct 2026, starting about 20:05 UTC.
# Sample   : Binance spot and Bybit spot; BTCUSDT, ETHUSDT, SOLUSDT, XRPUSDT;
#            22 Oct - 5 Nov 2026 (7 days before and 7 days after the hack day).
#
# What this script does:
#   1. Data inventory: which exchange / data type / day / hour / symbol files
#      exist, which are missing, how big they are and how many rows they hold
#   2. Data quality: trades per hour, longest gap without a trade, feed latency
#      (replaces the old "collector stability" section: the vendor data has no
#      runs / connection_events tables)
#   3. Trades on the hack day: activity per exchange and pair
#   4. Slide 7: ETH/USDT on Binance in 10-minute bins, 29 Oct vs. the
#      average of the 7 days before (22-28 Oct); same picture for all pairs
#   5. Cross-section and timeline: daily turnover on the hack day and in the
#      week after, relative to the week before
#
# Input : data/vendor/exchange=.../data_type=.../date=.../hour=.../SYMBOL.parquet
#         as written by py/download_vendor_data.py (not in the repo).
# Output: tables printed to the console, figures in ./figures
#
# Packages: install.packages(c("arrow", "dplyr", "tidyr", "ggplot2"))
# Usage   : run from the repository root, e.g. source("R/01_first_look.R") in
#           RStudio with the working directory set to MM_Project, or
#           Rscript R/01_first_look.R in Terminal. If the data is elsewhere, set
#           the environment variable MM_DATA_DIR to the folder that contains
#           the exchange=... folders.
#
# Memory  : the trades are read one exchange and day at a time and condensed to
#           10-minute bins straight away, so the full ~15 days of tick data is
#           never in memory at once. The order book is not read here (see the end).
# =============================================================================

library(arrow)
library(dplyr)
library(tidyr)
library(ggplot2)

# ---- 0. Settings ------------------------------------------------------------

data_dir <- path.expand(Sys.getenv("MM_DATA_DIR", unset = "data/vendor"))
setwd("~/MM_Project")

fig_dir  <- "figures"
dir.create(fig_dir, showWarnings = FALSE)
stopifnot("data folder not found: run from the repo root or set MM_DATA_DIR" = dir.exists(data_dir))

exchanges <- c("binance_spot", "bybit_spot")
symbols   <- c("BTCUSDT", "ETHUSDT", "SOLUSDT", "XRPUSDT")

all_days      <- seq(as.Date("2026-10-22"), as.Date("2026-11-05"), by = "day")
event_day     <- as.Date("2026-10-29")                          # Thursday
baseline_days <- seq(as.Date("2026-10-22"), as.Date("2026-10-28"), by = "day")  # full week before
post_days     <- seq(as.Date("2026-10-30"), as.Date("2026-11-05"), by = "day")  # full week after
hack_start    <- 20 + 5 / 60                                    # 20:05 UTC, as hours (press reports)

focus_exchange <- "binance_spot"                                # the pair on slide 7
focus_symbol   <- "ETHUSDT"

# colours used in the deck
col_rust <- "#B5432C"
col_blue <- "#255B8C"
col_exch <- c(binance_spot = col_rust, bybit_spot = col_blue)

slot_label <- function(slot) sprintf("%02d:%02d", (slot * 10) %/% 60, (slot * 10) %% 60)
pretty_pair <- function(exchange, symbol) paste(sub("_spot", "", exchange), sub("USDT$", "/USDT", symbol))

# ---- 1. Data inventory ------------------------------------------------------

files <- list.files(data_dir, pattern = "\\.parquet$", recursive = TRUE, full.names = TRUE)
inventory <- tibble(file = files) |>
  mutate(
    exchange  = sub(".*exchange=([^/]+)/.*", "\\1", file),
    data_type = sub(".*data_type=([^/]+)/.*", "\\1", file),
    date      = as.Date(sub(".*date=([0-9-]+)/.*", "\\1", file)),
    hour      = as.integer(sub(".*hour=([0-9]+)/.*", "\\1", file)),
    symbol    = sub("\\.parquet$", "", basename(file)),
    mb        = file.size(file) / 1e6,
    # row count from the parquet footer: cheap, does not read the data
    rows      = vapply(file, function(f) ParquetFileReader$create(f)$num_rows, numeric(1))
  )

inventory |>
  group_by(exchange, data_type) |>
  summarise(files = n(), days = n_distinct(date), first = min(date), last = max(date),
            total_gb = round(sum(mb) / 1e3, 2), rows_m = round(sum(rows) / 1e6, 1), .groups = "drop") |>
  print()

# every exchange x data type x day x hour x symbol that should exist
expected <- expand_grid(exchange = exchanges, data_type = c("trades", "orderbook"),
                        date = all_days, hour = 0:23, symbol = symbols)
missing <- anti_join(expected, inventory, by = c("exchange", "data_type", "date", "hour", "symbol"))
cat("\nMissing files:", nrow(missing), "of", nrow(expected), "\n")
if (nrow(missing) > 0) print(count(missing, exchange, data_type, date, name = "missing_files"), n = 60)

# files that exist but are empty
empty <- inventory |> filter(rows == 0)
cat("Empty files:", nrow(empty), "\n\n")
if (nrow(empty) > 0) print(select(empty, exchange, data_type, date, hour, symbol), n = Inf)

# ---- 2 + 3. Trades: read day by day, condense to 10-minute bins -------------
# Trades columns: received_time (ns, vendor clock), event_time / trade_time (ms,
# exchange clock), symbol, trade_id, price and quantity (stored as text),
# is_buyer_maker, order_type.
# is_buyer_maker = TRUE means the buyer was the resting order, so the TAKER SOLD.
# Taker buy = +, taker sell = -.

read_trades_day <- function(exchange, d) {
  dir <- file.path(data_dir, paste0("exchange=", exchange), "data_type=trades", paste0("date=", d))
  if (!dir.exists(dir)) return(NULL)
  tr <- open_dataset(dir, partitioning = NULL) |>          # files already contain `symbol`
    filter(symbol %in% symbols) |>
    transmute(symbol,
              t_ms   = as.numeric(trade_time),
              lat_ms = as.numeric(received_time - event_time * 1000000L) / 1e6,   # ns arithmetic in int64
              price  = as.numeric(price),
              qty    = as.numeric(quantity),
              is_buyer_maker) |>
    collect()

  tr <- tr |>
    mutate(
      day    = as.Date(as.POSIXct(t_ms / 1000, origin = "1970-01-01", tz = "UTC")),
      slot   = (t_ms %/% 600000) %% 144,                     # 10-minute bin of the UTC day, 0..143
      hour   = slot %/% 6,
      usd    = price * qty,
      signed = if_else(is_buyer_maker, -usd, usd)
    ) |>
    filter(day == as.Date(d))                                # drop the odd trade stamped on the next day

  slots <- tr |>
    group_by(symbol, day, slot) |>
    summarise(n = n(), usd_m = sum(usd) / 1e6, imb_m = sum(signed) / 1e6,
              buy_n = sum(!is_buyer_maker), px_mean = mean(price),
              px_low = min(price), px_high = max(price), .groups = "drop")

  quality <- tr |>
    mutate(h0 = (t_ms %/% 3.6e6) * 3.6e6) |>
    arrange(symbol, t_ms) |>
    group_by(symbol, day, hour) |>
    summarise(n = n(),
              # longest stretch without a trade, counting from the start and to the end of the hour
              max_gap_s = max(diff(c(first(h0), t_ms, first(h0) + 3.6e6))) / 1000,
              lat_ms_median = median(lat_ms), .groups = "drop")

  list(slots = mutate(slots, exchange = exchange), quality = mutate(quality, exchange = exchange))
}

pieces <- list()
for (ex in exchanges) for (d in as.character(all_days)) {
  cat("reading trades", ex, d, "\n")
  pieces[[paste(ex, d)]] <- read_trades_day(ex, d)
}
slots   <- bind_rows(lapply(pieces, `[[`, "slots"))
quality <- bind_rows(lapply(pieces, `[[`, "quality"))
rm(pieces); invisible(gc())

# ---- 2. Data quality ----------------------------------------------------------

quality <- quality |>
  complete(nesting(exchange, symbol), day = all_days, hour = 0:23,
           fill = list(n = 0, max_gap_s = 3600))               # an hour with no trade = one big gap

cat("\nHours with no trades or a gap of more than 60 seconds:\n")
quality |> filter(n == 0 | max_gap_s > 60) |> arrange(exchange, symbol, day, hour) |> print(n = 50)

cat("\nFeed latency (vendor receive time minus exchange time), median per exchange and day, ms:\n")
quality |>
  group_by(exchange, day) |>
  summarise(lat_ms = round(median(lat_ms_median, na.rm = TRUE)), .groups = "drop") |>
  pivot_wider(names_from = exchange, values_from = lat_ms) |>
  print(n = Inf)

p_cov <- quality |>
  mutate(time = as.POSIXct(day) + hour * 3600, pair = sub("USDT$", "/USDT", symbol)) |>
  ggplot(aes(time, pmax(n, 1), colour = exchange)) +
  geom_line(linewidth = 0.4) +
  geom_vline(xintercept = as.POSIXct(event_day) + hack_start * 3600, linetype = "dashed") +
  scale_y_log10() +
  scale_colour_manual(values = col_exch) +
  facet_wrap(~pair, ncol = 1) +
  labs(title = "Trades per hour, 22 Oct - 5 Nov 2026",
       subtitle = "Dips to 1 = hours without trades (data gaps); dashed line = hack start, 29 Oct 20:05 UTC",
       x = NULL, y = "trades per hour (log scale)", colour = NULL) +
  theme_minimal(base_size = 12) +
  theme(legend.position = "top")
ggsave(file.path(fig_dir, "01_trades_per_hour.png"), p_cov, width = 10, height = 8, dpi = 150)

# ---- 3. Hack-day overview per exchange and pair ------------------------------

slots |>
  filter(day == event_day) |>
  group_by(exchange, symbol) |>
  summarise(trades = sum(n), turnover_usd_m = round(sum(usd_m), 1),
            share_buy = round(sum(buy_n) / sum(n), 3),
            net_taker_usd_m = round(sum(imb_m), 1), .groups = "drop") |>
  arrange(desc(turnover_usd_m)) |>
  print(n = Inf)

# ---- 4. Slide 7: 10-minute bins vs. the week before ----------------------------

slots <- slots |>
  complete(nesting(exchange, symbol), day = all_days, slot = 0:143,
           fill = list(n = 0, usd_m = 0, imb_m = 0, buy_n = 0))   # empty bins count as zero

baseline <- slots |>
  filter(day %in% baseline_days) |>
  group_by(exchange, symbol, slot) |>
  summarise(base_usd_m = mean(usd_m), base_n = mean(n), .groups = "drop")

hack <- slots |>
  filter(day == event_day) |>
  left_join(baseline, by = c("exchange", "symbol", "slot")) |>
  mutate(ratio = usd_m / base_usd_m)

focus <- hack |> filter(exchange == focus_exchange, symbol == focus_symbol)
focus_name <- pretty_pair(focus_exchange, focus_symbol)

# key numbers for the slide
peak <- focus |> slice_max(usd_m, n = 1, with_ties = FALSE)
cat(sprintf("\n%s, peak bin %s UTC: $%.1fM traded vs. $%.1fM baseline (%.0fx)\n",
            focus_name, slot_label(peak$slot), peak$usd_m, peak$base_usd_m, peak$ratio))

ref <- focus |> filter(slot == 119)                              # 19:50-20:00 UTC, just before the reported start
low <- focus |> filter(slot >= 120) |> slice_min(px_low, n = 1, with_ties = FALSE)   # lowest price after 20:00
cat(sprintf("Price: %.2f (mean 19:50 bin) -> low %.2f in bin %s (%.1f%%)\n",
            ref$px_mean, low$px_low, slot_label(low$slot), 100 * (low$px_low / ref$px_mean - 1)))
cat(sprintf("Bin 19:50 UTC: $%.1fM vs. $%.1fM baseline (%.1fx), net taker flow $%.1fM\n",
            ref$usd_m, ref$base_usd_m, ref$ratio, ref$imb_m))

base_label <- "22-28 Oct average"
p_focus <- focus |>
  filter(slot >= 108) |>                                         # 18:00 UTC onwards
  mutate(hour = (slot + 0.5) / 6) |>
  ggplot(aes(hour)) +
  geom_col(aes(y = usd_m, fill = "29 Oct"), width = 0.14) +
  geom_line(aes(y = base_usd_m, colour = base_label), linewidth = 1) +
  geom_vline(xintercept = hack_start, linetype = "dashed") +
  annotate("text", x = hack_start + 0.1, y = Inf, label = "Hack starts 20:05 UTC",
           hjust = 0, vjust = 1.5, fontface = "bold", size = 4) +
  scale_fill_manual(values = c("29 Oct" = col_rust), name = NULL) +
  scale_colour_manual(values = setNames(col_blue, base_label), name = NULL) +
  scale_x_continuous(breaks = 18:24, labels = sprintf("%02d:00", 18:24)) +
  labs(title = paste0(focus_name, ": turnover per 10 minutes"),
       subtitle = "Baseline = same bin averaged over the 7 days before (22-28 Oct)",
       x = "UTC", y = "$ million") +
  theme_minimal(base_size = 13) +
  theme(legend.position = "top")
ggsave(file.path(fig_dir, "02_focus_pair_turnover.png"), p_focus, width = 9, height = 5, dpi = 150)

# the same picture for all 8 exchange-pair combinations
p_all <- hack |>
  filter(slot >= 108) |>
  mutate(hour = (slot + 0.5) / 6, pair = pretty_pair(exchange, symbol)) |>
  ggplot(aes(hour)) +
  geom_col(aes(y = usd_m), fill = col_rust, width = 0.14) +
  geom_line(aes(y = base_usd_m), colour = col_blue, linewidth = 0.8) +
  geom_vline(xintercept = hack_start, linetype = "dashed") +
  scale_x_continuous(breaks = seq(18, 24, 2), labels = sprintf("%02d:00", seq(18, 24, 2))) +
  facet_wrap(~pair, ncol = 2, scales = "free_y") +
  labs(title = "Turnover per 10 minutes on 29 Oct (bars) vs. 22-28 Oct average (line)",
       x = "UTC", y = "$ million") +
  theme_minimal(base_size = 12)
ggsave(file.path(fig_dir, "03_all_pairs_turnover.png"), p_all, width = 10, height = 9, dpi = 150)

# ---- 5. Cross-section and timeline: daily turnover relative to the week before --

daily <- slots |>
  group_by(exchange, symbol, day) |>
  summarise(usd_m = sum(usd_m), trades = sum(n), .groups = "drop") |>
  group_by(exchange, symbol) |>
  mutate(rel = usd_m / mean(usd_m[day %in% baseline_days])) |>  # 1 = average day of the week before
  ungroup()

multiple <- daily |>
  group_by(exchange, symbol) |>
  summarise(
    baseline_usd_m = mean(usd_m[day %in% baseline_days]),
    hack_usd_m     = usd_m[day == event_day],
    post_usd_m     = mean(usd_m[day %in% post_days]),
    hack_multiple  = hack_usd_m / baseline_usd_m,
    post_multiple  = post_usd_m / baseline_usd_m,
    .groups = "drop"
  ) |>
  arrange(desc(hack_multiple))
print(multiple, n = Inf, width = Inf)

p_mult <- multiple |>
  mutate(pair = pretty_pair(exchange, symbol)) |>
  pivot_longer(c(hack_multiple, post_multiple), names_to = "period", values_to = "multiple") |>
  mutate(period = recode(period, hack_multiple = "29 Oct (hack day)",
                         post_multiple = "30 Oct - 5 Nov average")) |>
  ggplot(aes(reorder(pair, multiple), multiple, fill = period)) +
  geom_col(position = position_dodge(width = 0.8), width = 0.75) +
  geom_hline(yintercept = 1, linetype = "dashed") +
  coord_flip() +
  scale_fill_manual(values = c(col_rust, col_blue)) +
  labs(title = "Daily turnover relative to the 22-28 Oct average",
       x = NULL, y = "multiple of baseline turnover", fill = NULL) +
  theme_minimal(base_size = 13) +
  theme(legend.position = "top")
ggsave(file.path(fig_dir, "04_turnover_multiple.png"), p_mult, width = 9, height = 5.5, dpi = 150)

p_time <- daily |>
  mutate(pair = sub("USDT$", "/USDT", symbol)) |>
  ggplot(aes(day, rel, colour = exchange)) +
  annotate("rect", xmin = min(baseline_days) - 0.5, xmax = max(baseline_days) + 0.5,
           ymin = -Inf, ymax = Inf, fill = "grey92") +
  geom_hline(yintercept = 1, linetype = "dashed") +
  geom_vline(xintercept = event_day, linetype = "dotted") +
  geom_line(linewidth = 0.8) +
  geom_point(size = 1.5) +
  scale_colour_manual(values = col_exch) +
  scale_x_date(date_breaks = "2 days", date_labels = "%d %b") +
  facet_wrap(~pair, ncol = 2) +
  labs(title = "Daily turnover, 22 Oct - 5 Nov 2026, relative to the week before",
       subtitle = "Grey = baseline week (22-28 Oct, average = 1); dotted line = hack day 29 Oct",
       x = NULL, y = "turnover / baseline average", colour = NULL) +
  theme_minimal(base_size = 12) +
  theme(legend.position = "top")
ggsave(file.path(fig_dir, "05_daily_turnover_timeline.png"), p_time, width = 10, height = 6.5, dpi = 150)

cat("\nFigures written to", normalizePath(fig_dir), "\n")

# ---- Next steps ---------------------------------------------------------------
# The order book (data_type=orderbook, about 2-15 MB per file and hour) comes in
# long format: one row per price level change, with columns received_time (ns),
# event_time (ms), transaction_time, symbol, event_type ("snapshot" at the start
# of each file, then "update"), side ("bid"/"ask"), price and quantity (text;
# quantity 0 = the level was removed), plus update ids. order_count is empty.
# Next script: rebuild the book from snapshot + updates and condense it to a
# 1-second panel (best bid/ask, spread, depth, weighted spread s(q)), then
# estimate spreads, price impact (lambda, beta, gamma) and VPIN on that panel,
# 22-28 Oct vs. 29 Oct vs. 30 Oct - 5 Nov.
