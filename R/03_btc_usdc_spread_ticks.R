# =============================================================================
# 03_btc_usdc_spread_ticks.R
# Market Microstructure group project: BTC/USDC quoted spread in cents and in
# ticks, 20 Oct - 2 Nov 2026, on Binance, Bybit, KuCoin and OKX
#
# What this script does:
#   1. Builds a 1-minute BTC/USDC spread panel from book_updates (best bid/ask =
#      first level of the stored book), time-weighted within each minute.
#      Cached in <data>/derived/ (reads the order book once, about 5 minutes).
#   2. Plots the spread in cents per 10 minutes over the whole period, one panel
#      per exchange: grey = no order book data, lines = hack start and the
#      reopening of Binance withdrawals.
#   3. Tables: daily spread in cents and ticks, and the spread by phase
#      (baseline / before hack / hack / withdrawals suspended / reopened).
#
# Ticks: Binance quotes BTC/USDC in steps of 0.01 USDC (1 cent), Bybit, KuCoin
#   and OKX in steps of 0.10 USDC (10 cents). So "1 tick" is 1 cent on Binance
#   but 10 cents elsewhere; the script checks these tick sizes in the data.
#
# Event times (UTC):
#   - Hack starts 29 Oct 20:05 (press reports, as in the proposal deck).
#   - Withdrawals reopen 1 Nov: phase one ran 06:00-09:00 UTC with the bitcoin
#     network first (Cointelegraph, CNBC). The line is drawn at 06:00; check
#     Binance's own announcement before quoting the exact time.
#
# Input : data/<table>/date=YYYY-MM-DD/part-0.parquet (default ./data, or set the
#         environment variable MM_DATA_DIR)
# Output: figures/08_btc_usdc_spread_cents.png, tables/btc_usdc_spread_*.csv
#
# Packages: install.packages(c("arrow", "dplyr", "tidyr", "ggplot2"))
# Usage   : run from the repository root, e.g.  Rscript R/03_btc_usdc_spread_ticks.R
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

pair          <- "BTC/USDC"
tick_usd      <- c(binance = 0.01, bybit = 0.10, kucoin = 0.10, okx = 0.10)
hack_time     <- as.POSIXct("2026-10-29 20:05", tz = "UTC")
freeze_end    <- as.POSIXct("2026-10-29 22:30", tz = "UTC")   # end of the freezes (deck)
reopen_time   <- as.POSIXct("2026-11-01 06:00", tz = "UTC")   # phase one of withdrawals, BTC first
baseline_days <- as.Date(c("2026-10-20", "2026-10-21", "2026-10-23", "2026-10-27", "2026-10-28"))
bin_min       <- 10L   # minutes per point in the chart

col_series <- "#255B8C"   # colours of the proposal deck
col_hack   <- "#B5432C"
col_reopen <- "#191919"

minute_to_time <- function(m) as.POSIXct(as.numeric(m) * 60, origin = "1970-01-01", tz = "UTC")
safe_min <- function(x) if (all(is.na(x))) NA_real_ else min(x, na.rm = TRUE)

# ---- 1. BTC/USDC spread panel (1 minute, cached) ----------------------------

spread_one_day <- function(file) {
  day   <- as.Date(sub(".*date=([0-9-]+).*", "\\1", file))
  first <- as.integer(as.numeric(as.POSIXct(day, tz = "UTC")))   # first second of the day

  # best bid / ask: the first price in the JSON text, e.g. [["80821.51","0.25"],...
  secs <- open_dataset(file) |>
    filter(symbol == pair) |>
    select(exchange, ts_recv, bids, asks) |>
    mutate(bid = as.numeric(sub("\".*$", "", substr(bids, 4L, 40L))),
           ask = as.numeric(sub("\".*$", "", substr(asks, 4L, 40L))),
           sec = ts_recv %/% 1000L) |>
    mutate(spread_usd = ask - bid) |>
    group_by(exchange, sec) |>
    summarise(min_usd = min(spread_usd), spread_usd = mean(spread_usd), .groups = "drop") |>
    collect() |>
    mutate(sec = as.integer(sec)) |>
    filter(sec >= first, sec < first + 86400L)

  secs |>
    mutate(one_tick = spread_usd < 1.5 * unname(tick_usd[exchange])) |>   # spread at the minimum
    # carry the book forward second by second, at most 60 s
    complete(exchange, sec = first:(first + 86399L)) |>
    arrange(exchange, sec) |>
    mutate(seen = if_else(is.na(spread_usd), NA_integer_, sec)) |>
    group_by(exchange) |>
    fill(spread_usd, one_tick, seen) |>
    ungroup() |>
    mutate(fresh = !is.na(seen) & sec - seen <= 60L) |>
    group_by(exchange, minute = sec %/% 60L) |>
    summarise(spread_usd = mean(spread_usd[fresh]),
              pct_1tick  = 100 * mean(one_tick[fresh]),
              coverage   = mean(fresh),                     # share of the minute with a live book
              min_usd    = safe_min(min_usd),               # smallest quoted spread, for the tick check
              .groups = "drop") |>
    mutate(across(c(spread_usd, pct_1tick), \(x) if_else(is.nan(x), NA_real_, x)))
}

cache <- file.path(cache_dir, "btc_usdc_spread_1min.parquet")
if (!file.exists(cache)) {
  book_files <- sort(list.files(file.path(data_dir, "book_updates"), pattern = "part-0\\.parquet$",
                                recursive = TRUE, full.names = TRUE))
  panel <- bind_rows(lapply(book_files, function(f) {
    cat("BTC/USDC panel:", f, "\n")
    spread_one_day(f)
  }))
  write_parquet(panel, cache)
}
panel <- read_parquet(cache) |>
  mutate(time  = minute_to_time(minute),
         day   = as.Date(time, tz = "UTC"),
         tick  = unname(tick_usd[exchange]),
         cents = 100 * spread_usd,
         ticks = spread_usd / tick)

# tick check: the smallest quoted spread should be exactly one tick
tick_check <- panel |>
  group_by(exchange) |>
  summarise(smallest_spread_usd = min(min_usd[min_usd > 0], na.rm = TRUE), .groups = "drop") |>
  mutate(tick_usd = unname(tick_usd[exchange]))
print(tick_check)
if (any(abs(tick_check$smallest_spread_usd - tick_check$tick_usd) > 1e-6)) {
  warning("Smallest observed spread differs from the assumed tick size: check tick_usd.")
}

# ---- 2. Chart: spread in cents per 10 minutes, whole period -----------------

first_min <- min(panel$minute) %/% 1440L * 1440L
last_min  <- (max(panel$minute) %/% 1440L + 1L) * 1440L
bins <- panel |>
  mutate(bin = minute %/% bin_min * bin_min) |>
  group_by(exchange, bin) |>
  summarise(cents = mean(cents, na.rm = TRUE), coverage = sum(coverage) / bin_min, .groups = "drop") |>
  complete(exchange, bin = seq(first_min, last_min - bin_min, by = bin_min),
           fill = list(coverage = 0)) |>                     # 22 Oct has no rows at all
  mutate(time    = minute_to_time(bin),
         missing = coverage < 0.5,                           # less than half the bin with a live book
         cents   = if_else(missing | is.nan(cents), NA_real_, cents))

# merge consecutive missing bins into grey blocks
gaps <- bins |>
  arrange(exchange, bin) |>
  group_by(exchange) |>
  mutate(block = cumsum(missing != lag(missing, default = FALSE))) |>
  filter(missing) |>
  group_by(exchange, block) |>
  summarise(xmin = min(time), xmax = max(time) + bin_min * 60, .groups = "drop")

events <- tibble(
  time   = c(hack_time, reopen_time),
  label  = c("Hack starts\n29 Oct 20:05 UTC", "Withdrawals\nreopen, BTC first\n1 Nov 06:00 UTC"),
  hjust  = c(1.04, -0.04),                                   # hack label left, reopen label right
  exchange = names(tick_usd)[1]                              # labels in the top panel only
)
one_tick  <- tibble(exchange = names(tick_usd), cents = 100 * tick_usd)
strip_lab <- setNames(sprintf("%s (tick %g cent%s)", names(tick_usd), 100 * tick_usd,
                              if_else(tick_usd == 0.01, "", "s")), names(tick_usd))

p <- ggplot(bins, aes(time, cents)) +
  # ymin = 0 becomes -Inf on the log scale, so the grey reaches the bottom (harmless warning)
  geom_rect(data = gaps, aes(xmin = xmin, xmax = xmax, ymin = 0, ymax = Inf),
            inherit.aes = FALSE, fill = "grey88") +
  geom_hline(data = one_tick, aes(yintercept = cents), linetype = "dotted", colour = "#666666") +
  geom_line(colour = col_series, linewidth = 0.35) +
  geom_vline(xintercept = hack_time, colour = col_hack, linetype = "dashed") +      # all panels
  geom_vline(xintercept = reopen_time, colour = col_reopen, linetype = "dashed") +
  geom_text(data = events, aes(x = time, y = Inf, label = label, hjust = hjust),
            vjust = 1.15, size = 3.2, lineheight = 0.9, colour = "#191919") +
  facet_wrap(~exchange, ncol = 1, scales = "free_y", labeller = as_labeller(strip_lab)) +
  scale_y_log10() +
  scale_x_datetime(date_breaks = "2 days", date_labels = "%d %b", expand = c(0, 0)) +
  labs(title = "BTC/USDC quoted spread per 10 minutes, 20 Oct to 2 Nov 2026",
       subtitle = "Time-weighted mean, cents (USDC), log scale. Dotted line: one tick, the smallest possible spread",
       caption = paste("Grey: no order book data (22 Oct file missing; collector down 25 Oct 22:23 to 26 Oct 07:24 UTC).",
                       "\nWithdrawal reopening: phase one 1 Nov 06:00-09:00 UTC, bitcoin network first (press reports)."),
       x = "UTC", y = "spread (cents)") +
  theme_minimal(base_size = 12) +
  theme(panel.grid.minor = element_blank(),
        plot.title.position = "plot",
        plot.caption = element_text(hjust = 0, colour = "#666666"),
        strip.text = element_text(face = "bold", hjust = 0))
ggsave(file.path(fig_dir, "08_btc_usdc_spread_cents.png"), p, width = 12, height = 9, dpi = 150)

# ---- 3. Tables ----------------------------------------------------------------

# daily level
daily <- panel |>
  group_by(exchange, day) |>
  summarise(cents = mean(cents, na.rm = TRUE), ticks = mean(ticks, na.rm = TRUE),
            pct_1tick = mean(pct_1tick, na.rm = TRUE), coverage = mean(coverage), .groups = "drop") |>
  mutate(across(c(cents, ticks, pct_1tick), \(x) if_else(is.nan(x), NA_real_, x)))
write.csv(daily, file.path(tab_dir, "btc_usdc_spread_daily.csv"), row.names = FALSE)

cat("\nBTC/USDC mean spread per day, in ticks (1 tick = 1 cent on Binance, 10 cents elsewhere):\n")
daily |>
  transmute(day, exchange, ticks = round(ticks, 2)) |>
  pivot_wider(names_from = exchange, values_from = ticks) |>
  print(n = Inf)

# by phase. Note: "withdrawals suspended" contains Saturday 31 Oct and
# "withdrawals reopened" Sunday 1 Nov; the baseline days are weekdays.
phase_levels <- c("Baseline days", "29 Oct before hack", "Hack 20:05-22:30",
                  "Withdrawals suspended", "Withdrawals reopened")
phases <- panel |>
  mutate(phase = case_when(
    day %in% baseline_days                       ~ phase_levels[1],
    day == as.Date("2026-10-29") & time < hack_time ~ phase_levels[2],
    time >= hack_time  & time < freeze_end       ~ phase_levels[3],
    time >= freeze_end & time < reopen_time      ~ phase_levels[4],
    time >= reopen_time                          ~ phase_levels[5]
  )) |>
  filter(!is.na(phase)) |>
  mutate(phase = factor(phase, levels = phase_levels)) |>
  group_by(exchange, phase) |>
  summarise(cents = mean(cents, na.rm = TRUE), ticks = mean(ticks, na.rm = TRUE),
            pct_1tick = mean(pct_1tick, na.rm = TRUE), .groups = "drop")
write.csv(phases, file.path(tab_dir, "btc_usdc_spread_phases.csv"), row.names = FALSE)

cat("\nBTC/USDC mean spread by phase, in cents:\n")
phases |>
  transmute(exchange, phase, cents = round(cents, 1)) |>
  pivot_wider(names_from = phase, values_from = cents) |>
  print(width = Inf)

cat("\nShare of time the spread is exactly one tick, in %:\n")
phases |>
  transmute(exchange, phase, pct = round(pct_1tick)) |>
  pivot_wider(names_from = phase, values_from = pct) |>
  print(width = Inf)
