# =============================================================================
# 02_spread_volume.R
# Market Microstructure group project: spreads and trading volume around the
# Binance hack of 29 Oct 2026
#
# Questions:
#   A. How did the quoted bid-ask spread behave before and after the hack?
#   B. How did trading volume (turnover) behave before and during the hack?
#
# What this script does:
#   1. Spread panel: best bid / best ask from book_updates, one value per pair
#      and minute (time-weighted). Built once and cached, because it reads the
#      full order book (~7 GB, about 5 minutes).
#   2. Trade panel: number of trades, turnover and taker-buy turnover per minute.
#   3. Spreads: daily level 20 Oct - 2 Nov, 10-minute path around the hack, and
#      a phase table (before / hack / after) against the baseline.
#   4. Volume: the same three views for turnover.
#
# Definitions:
#   - Each book_updates row holds the top 20 (KuCoin: 50) levels, best first,
#     so best bid/ask = the first level of `bids` / `asks`.
#   - Quoted spread in bps = 10,000 * (ask - bid) / midquote.
#   - Time-weighted: per pair, the last state of the book is carried forward
#     second by second (for at most 60 s), then averaged per minute.
#   - On liquid pairs the spread sits at one tick most of the time, so the
#     median hardly moves. We therefore report the mean spread and the share of
#     time the spread is wider than one tick (tick = smallest spread of the day).
#   - Baseline = the same clock-time window averaged over the five normal
#     weekdays from the proposal: 20, 21, 23, 27 and 28 Oct.
#
# Data gaps (checked in the data, see branch exploration_Chris):
#   - book_updates has no file for 22 Oct (trades are complete that day).
#   - The collector received nothing from 25 Oct 22:23 to 26 Oct 07:24 UTC.
#   Neither touches the baseline days or 27 Oct - 2 Nov.
#
# Input : data/<table>/date=YYYY-MM-DD/part-0.parquet (default ./data, or set the
#         environment variable MM_DATA_DIR)
# Output: figures/04-07_*.png, tables/*.csv, key tables printed to the console,
#         cached panels in <data>/derived/ (delete them to rebuild)
#
# Packages: install.packages(c("arrow", "dplyr", "tidyr", "ggplot2"))
# Usage   : run from the repository root, e.g.  Rscript R/02_spread_volume.R
# =============================================================================

library(arrow)
library(dplyr)
library(tidyr)
library(ggplot2)

# ---- 0. Settings ------------------------------------------------------------

data_dir  <- path.expand(Sys.getenv("MM_DATA_DIR", unset = "data"))
fig_dir   <- "figures"
tab_dir   <- "tables"
cache_dir <- file.path(data_dir, "derived")
for (d in c(fig_dir, tab_dir, cache_dir)) dir.create(d, showWarnings = FALSE, recursive = TRUE)

event_day       <- as.Date("2026-10-29")
baseline_days   <- as.Date(c("2026-10-20", "2026-10-21", "2026-10-23", "2026-10-27", "2026-10-28"))
incomplete_days <- as.Date(c("2026-10-22", "2026-10-25", "2026-10-26"))
hack_start      <- 20 * 60 + 5    # 20:05 UTC, in minutes after midnight
freeze_end      <- 22 * 60 + 30   # 22:30 UTC, freezes done (proposal deck)

# phases: a window of clock time on one day, compared with the same window on the baseline days
phases <- tribble(
  ~phase,                ~day,                    ~from,       ~to,
  "29 Oct before hack",  event_day,               0,           hack_start,
  "29 Oct hack",         event_day,               hack_start,  freeze_end,
  "29 Oct after 22:30",  event_day,               freeze_end,  1440,
  "30 Oct (Fri)",        as.Date("2026-10-30"),   0,           1440,
  "31 Oct (Sat)",        as.Date("2026-10-31"),   0,           1440,
  "1 Nov (Sun)",         as.Date("2026-11-01"),   0,           1440,
  "2 Nov (Mon)",         as.Date("2026-11-02"),   0,           1440
) |>
  mutate(phase = factor(phase, levels = phase))
# window shown in the 10-minute charts
zoom_from <- as.POSIXct("2026-10-29 16:00", tz = "UTC")
zoom_to   <- as.POSIXct("2026-10-30 04:00", tz = "UTC")

col_event    <- "#B5432C"   # colours of the proposal deck
col_base     <- "#255B8C"
col_exchange <- c(binance = "#257de0", bybit = "#f47230", kucoin = "#00b894", okx = "#f2a600")

theme_mm <- theme_minimal(base_size = 12) +
  theme(panel.grid.minor = element_blank(),
        legend.position = "top",
        plot.title.position = "plot",
        plot.caption = element_text(hjust = 0, colour = "#666666"),
        strip.text = element_text(face = "bold"))

minute_to_time <- function(m) as.POSIXct(as.numeric(m) * 60, origin = "1970-01-01", tz = "UTC")
add_time <- function(df) {
  df |> mutate(time  = minute_to_time(minute),
               day   = as.Date(time, tz = "UTC"),
               clock = as.integer(minute %% 1440L))   # minute of the UTC day, 0..1439
}

# ---- 1. Spread panel (1 minute, cached) -------------------------------------

spread_one_day <- function(file) {
  day   <- as.Date(sub(".*date=([0-9-]+).*", "\\1", file))
  first <- as.integer(as.numeric(as.POSIXct(day, tz = "UTC")))   # first second of the day

  # best bid / ask: the first price in the JSON text, e.g. [["2350.35","28.57"],...
  secs <- open_dataset(file) |>
    select(exchange, symbol, ts_recv, bids, asks) |>
    mutate(bid = as.numeric(sub("\".*$", "", substr(bids, 4L, 40L))),
           ask = as.numeric(sub("\".*$", "", substr(asks, 4L, 40L))),
           sec = ts_recv %/% 1000L) |>
    mutate(spread_px  = ask - bid,
           spread_bps = 1e4 * (ask - bid) / ((ask + bid) / 2)) |>
    group_by(exchange, symbol, sec) |>
    summarise(spread_bps = mean(spread_bps), px_mean = mean(spread_px),
              px_min = min(spread_px), .groups = "drop") |>
    collect() |>
    mutate(sec = as.integer(sec)) |>
    filter(sec >= first, sec < first + 86400L)

  secs |>
    group_by(exchange, symbol) |>
    mutate(tick = min(px_min[px_min > 0]),
           wide = px_mean > 1.5 * tick) |>                  # wider than one tick
    ungroup() |>
    select(exchange, symbol, sec, spread_bps, wide) |>
    # carry the book forward second by second, at most 60 s
    complete(nesting(exchange, symbol), sec = first:(first + 86399L)) |>
    arrange(exchange, symbol, sec) |>
    mutate(seen = if_else(is.na(spread_bps), NA_integer_, sec)) |>
    group_by(exchange, symbol) |>
    fill(spread_bps, wide, seen) |>
    ungroup() |>
    mutate(fresh = !is.na(seen) & sec - seen <= 60L) |>
    group_by(exchange, symbol, minute = sec %/% 60L) |>
    summarise(spread_bps = mean(spread_bps[fresh]),
              pct_wide   = 100 * mean(wide[fresh]),
              coverage   = mean(fresh),                     # share of the minute with a live book
              .groups = "drop") |>
    mutate(across(c(spread_bps, pct_wide), \(x) if_else(is.nan(x), NA_real_, x)))
}

spread_cache <- file.path(cache_dir, "spread_1min.parquet")
if (!file.exists(spread_cache)) {
  book_files <- sort(list.files(file.path(data_dir, "book_updates"), pattern = "part-0\\.parquet$",
                                recursive = TRUE, full.names = TRUE))
  spread_1min <- bind_rows(lapply(book_files, function(f) {
    cat("spread panel:", f, "\n")
    spread_one_day(f)
  }))
  write_parquet(spread_1min, spread_cache)
}
spread_1min <- read_parquet(spread_cache) |> add_time()

# ---- 2. Trade panel (1 minute, cached) --------------------------------------

trades_cache <- file.path(cache_dir, "trades_1min.parquet")
if (!file.exists(trades_cache)) {
  cat("trade panel ...\n")
  open_dataset(file.path(data_dir, "trades"), partitioning = NULL) |>
    select(exchange, symbol, ts_exchange, price, qty, side) |>
    mutate(usd    = as.numeric(price) * as.numeric(qty),   # quote currency (USDT / USDC)
           minute = ts_exchange %/% 60000L) |>
    mutate(buy_usd = if_else(side == "buy", usd, 0)) |>    # taker side = buy
    group_by(exchange, symbol, minute) |>
    summarise(n = n(), usd = sum(usd), buy_usd = sum(buy_usd), .groups = "drop") |>
    collect() |>
    mutate(minute = as.integer(minute)) |>
    write_parquet(trades_cache)
}
trades_1min <- read_parquet(trades_cache)
all_minutes <- seq(min(trades_1min$minute) %/% 1440L * 1440L,
                   (max(trades_1min$minute) %/% 1440L + 1L) * 1440L - 1L)
trades_1min <- trades_1min |>
  complete(nesting(exchange, symbol), minute = all_minutes,
           fill = list(n = 0L, usd = 0, buy_usd = 0)) |>      # minutes without trades = 0
  add_time()

# ---- Helpers: phase table and 10-minute path vs. baseline -------------------

# fn summarises one pair over one window of one day; the event value is the
# phase's own day, the baseline value is the mean over the baseline days
compare_phases <- function(panel, fn) {
  event <- panel |>
    inner_join(phases, by = "day", relationship = "many-to-many") |>
    filter(clock >= from, clock < to) |>
    group_by(exchange, symbol, phase, day) |>
    fn()
  base <- panel |>
    filter(day %in% baseline_days) |>
    cross_join(select(phases, phase, from, to)) |>
    filter(clock >= from, clock < to) |>
    group_by(exchange, symbol, phase, day) |>
    fn() |>
    group_by(exchange, symbol, phase) |>
    summarise(across(where(is.numeric), \(x) mean(x, na.rm = TRUE)), .groups = "drop")
  inner_join(select(event, -day), base, by = c("exchange", "symbol", "phase"),
             suffix = c("_event", "_base"))
}

# fn summarises one pair over one 10-minute slot of one day
path_10min <- function(panel, fn) {
  panel <- panel |> mutate(slot = clock %/% 10L, bin = minute_to_time(minute %/% 10L * 10L))
  event <- panel |>
    filter(time >= zoom_from, time < zoom_to) |>
    group_by(exchange, symbol, bin, slot) |>
    fn()
  base <- panel |>
    filter(day %in% baseline_days) |>
    group_by(exchange, symbol, day, slot) |>
    fn() |>
    group_by(exchange, symbol, slot) |>
    summarise(base = mean(value, na.rm = TRUE), .groups = "drop")
  left_join(event, base, by = c("exchange", "symbol", "slot")) |> rename(event = value)
}

shade_incomplete <- geom_rect(data = tibble(day = incomplete_days),
                              aes(xmin = day - 0.5, xmax = day + 0.5, ymin = 0, ymax = Inf),
                              inherit.aes = FALSE, fill = "grey90")
shade_hack <- annotate("rect", xmin = as.POSIXct(event_day, tz = "UTC") + hack_start * 60,
                       xmax = as.POSIXct(event_day, tz = "UTC") + freeze_end * 60,
                       ymin = -Inf, ymax = Inf, fill = "grey88")
cap_incomplete <- paste("Grey days: incomplete data (22 Oct no order book; collector down",
                        "25 Oct 22:23 to 26 Oct 07:24 UTC). Dashed line: hack day, 29 Oct.")
cap_zoom <- paste("Shaded: 20:05-22:30 UTC, from the start of the hack to the freezes.",
                  "Baseline: same 10-minute slot averaged over 20, 21, 23, 27 and 28 Oct.")

# ---- 3. Spreads --------------------------------------------------------------

# 3a. daily level, 20 Oct - 2 Nov
all_days <- seq(min(trades_1min$day), max(trades_1min$day), by = "day")
spread_daily <- spread_1min |>
  group_by(exchange, symbol, day) |>
  summarise(spread_bps = mean(spread_bps, na.rm = TRUE), pct_wide = mean(pct_wide, na.rm = TRUE),
            coverage = mean(coverage), .groups = "drop") |>
  complete(nesting(exchange, symbol), day = all_days)     # 22 Oct stays empty
write.csv(spread_daily, file.path(tab_dir, "spread_daily.csv"), row.names = FALSE)

p_spread_daily <- ggplot(spread_daily, aes(day, spread_bps, colour = exchange)) +
  shade_incomplete +
  geom_vline(xintercept = event_day, linetype = "dashed", colour = "#666666") +
  geom_line(linewidth = 0.6) +
  geom_point(size = 1.6) +
  facet_wrap(~symbol, scales = "free_y") +
  scale_y_log10() +
  scale_x_date(date_breaks = "3 days", date_labels = "%d %b") +
  scale_colour_manual(values = col_exchange, name = NULL) +
  labs(title = "Quoted spread per day, 20 Oct to 2 Nov 2026",
       subtitle = "Time-weighted mean, bps of the midquote (log scale)",
       caption = cap_incomplete, x = NULL, y = "spread (bps)") +
  theme_mm
ggsave(file.path(fig_dir, "04_spread_daily.png"), p_spread_daily, width = 10, height = 6.5, dpi = 150)

# 3b. 10-minute path around the hack
spread_path <- path_10min(spread_1min, \(d) summarise(d, value = mean(spread_bps, na.rm = TRUE), .groups = "drop"))
write.csv(spread_path, file.path(tab_dir, "spread_hack_window_10min.csv"), row.names = FALSE)

p_spread_path <- ggplot(spread_path, aes(bin)) +
  shade_hack +
  geom_line(aes(y = base, colour = "Baseline (5 normal days)"), linewidth = 0.5) +
  geom_line(aes(y = event, colour = "29-30 Oct"), linewidth = 0.6) +
  facet_grid(exchange ~ symbol, scales = "free_y") +
  scale_colour_manual(values = c("29-30 Oct" = col_event, "Baseline (5 normal days)" = col_base), name = NULL) +
  scale_x_datetime(date_breaks = "4 hours", date_labels = "%H:%M") +
  labs(title = "Quoted spread per 10 minutes, 29 Oct 16:00 to 30 Oct 04:00 UTC",
       subtitle = "Time-weighted mean, bps of the midquote",
       caption = cap_zoom, x = "UTC", y = "spread (bps)") +
  theme_mm
ggsave(file.path(fig_dir, "05_spread_hack_window.png"), p_spread_path, width = 11, height = 8.5, dpi = 150)

# 3c. phase table: before / hack / after vs. baseline
spread_phases <- compare_phases(spread_1min, \(d) summarise(d,
  spread_bps = mean(spread_bps, na.rm = TRUE), pct_wide = mean(pct_wide, na.rm = TRUE), .groups = "drop")) |>
  mutate(ratio = spread_bps_event / spread_bps_base) |>
  arrange(exchange, symbol, phase)
write.csv(spread_phases, file.path(tab_dir, "spread_phases.csv"), row.names = FALSE)

cat("\nSpread relative to baseline (1 = normal, 2 = twice as wide), same clock window:\n")
spread_phases |>
  select(exchange, symbol, phase, ratio) |>
  mutate(ratio = round(ratio, 2)) |>
  pivot_wider(names_from = phase, values_from = ratio) |>
  print(n = Inf, width = Inf)

cat("\nShare of time the spread is wider than one tick, in % (event / baseline):\n")
spread_phases |>
  transmute(exchange, symbol, phase,
            v = sprintf("%.0f / %.0f", pct_wide_event, pct_wide_base)) |>
  pivot_wider(names_from = phase, values_from = v) |>
  print(n = Inf, width = Inf)

# ---- 4. Trading volume -------------------------------------------------------

# 4a. daily turnover, 20 Oct - 2 Nov
volume_daily <- trades_1min |>
  group_by(exchange, symbol, day) |>
  summarise(trades = sum(n), usd_m = sum(usd) / 1e6, buy_share = sum(buy_usd) / sum(usd), .groups = "drop")
write.csv(volume_daily, file.path(tab_dir, "volume_daily.csv"), row.names = FALSE)

p_volume_daily <- ggplot(volume_daily, aes(day, usd_m, colour = exchange)) +
  shade_incomplete +
  geom_vline(xintercept = event_day, linetype = "dashed", colour = "#666666") +
  geom_line(linewidth = 0.6) +
  geom_point(size = 1.6) +
  facet_wrap(~symbol, scales = "free_y") +
  scale_y_log10(labels = scales::label_number(accuracy = 1)) +
  scale_x_date(date_breaks = "3 days", date_labels = "%d %b") +
  scale_colour_manual(values = col_exchange, name = NULL) +
  labs(title = "Turnover per day, 20 Oct to 2 Nov 2026",
       subtitle = "$ million (USDT / USDC), log scale",
       caption = cap_incomplete, x = NULL, y = "$ million") +
  theme_mm
ggsave(file.path(fig_dir, "06_volume_daily.png"), p_volume_daily, width = 10, height = 6.5, dpi = 150)

# 4b. 10-minute turnover around the hack
volume_path <- path_10min(trades_1min, \(d) summarise(d, value = sum(usd) / 1e6, .groups = "drop"))
write.csv(volume_path, file.path(tab_dir, "volume_hack_window_10min.csv"), row.names = FALSE)

p_volume_path <- ggplot(volume_path, aes(bin)) +
  shade_hack +
  geom_col(aes(y = event, fill = "29-30 Oct"), width = 480, just = 0) +
  geom_step(aes(y = base, colour = "Baseline (5 normal days)"), linewidth = 0.5) +
  facet_grid(exchange ~ symbol, scales = "free_y") +
  scale_fill_manual(values = c("29-30 Oct" = col_event), name = NULL) +
  scale_colour_manual(values = c("Baseline (5 normal days)" = col_base), name = NULL) +
  scale_x_datetime(date_breaks = "4 hours", date_labels = "%H:%M") +
  labs(title = "Turnover per 10 minutes, 29 Oct 16:00 to 30 Oct 04:00 UTC",
       subtitle = "$ million (USDT / USDC)",
       caption = cap_zoom, x = "UTC", y = "$ million") +
  theme_mm
ggsave(file.path(fig_dir, "07_volume_hack_window.png"), p_volume_path, width = 11, height = 8.5, dpi = 150)

# 4c. phase table: turnover vs. baseline
volume_phases <- compare_phases(trades_1min, \(d) summarise(d,
  usd_m = sum(usd) / 1e6, trades = sum(n), buy_share = sum(buy_usd) / sum(usd), .groups = "drop")) |>
  mutate(ratio = usd_m_event / usd_m_base) |>
  arrange(exchange, symbol, phase)
write.csv(volume_phases, file.path(tab_dir, "volume_phases.csv"), row.names = FALSE)

cat("\nTurnover relative to baseline (1 = normal), same clock window:\n")
volume_phases |>
  select(exchange, symbol, phase, ratio) |>
  mutate(ratio = round(ratio, 1)) |>
  pivot_wider(names_from = phase, values_from = ratio) |>
  print(n = Inf, width = Inf)

cat("\nTaker-buy share of turnover, in % (event / baseline):\n")
volume_phases |>
  transmute(exchange, symbol, phase,
            v = sprintf("%.0f / %.0f", 100 * buy_share_event, 100 * buy_share_base)) |>
  pivot_wider(names_from = phase, values_from = v) |>
  print(n = Inf, width = Inf)

# ---- Next steps -------------------------------------------------------------
# - Effective and realized spreads: match trades to the midquote in this panel.
# - Depth and the weighted spread s(q) need the full book levels, not just level 1.
# - 31 Oct and 1 Nov are a weekend; the baseline is weekdays only, so read those
#   two columns with care.
