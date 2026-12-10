# Data quality and first findings

Branch `exploration_Chris`. Data: 20 Oct to 2 Nov 2026, four exchanges (Binance, Bybit, KuCoin, OKX), four pairs each (BTC/USDC, ETH/USDC, ETH/USDT, SOL/USDC). 55.6 M trades, 128.8 M order book rows (about 7.6 GB parquet). Times are UTC.

## Data errors and gaps

| # | Problem | Where | Impact |
|---|---|---|---|
| 1 | **Order book file missing** | `book_updates`, 22 Oct (all pairs) | No spreads that day; trades are complete |
| 2 | **Collector outage, 9 hours**: nothing received from any exchange | 25 Oct 22:23 to 26 Oct 07:24 | 25 and 26 Oct are incomplete. The collector restarted about every 7 minutes without a clean stop (75 runs have no `stopped_at`) |
| 3 | Short outages (all streams silent) | 24 Oct 14:55 (2 min, all exchanges); 26 Oct 22:16 (1.5 min, Bybit/KuCoin/OKX); 2 Nov 03:16 (1 min, KuCoin) | Negligible |
| 4 | `snapshots` table is empty | all days | Use `book_updates` instead |
| 5 | `connection_events` and `endpoint_latency` have 0 rows | 1 Nov | Collector logs only; market data that day is fine |
| 6 | Run IDs restart, so they are not unique across days | `runs` | Join on `id` and `date` |
| 7 | Exchange timestamp missing on 4.4 M Binance book rows (few on Bybit/KuCoin, none on OKX) | `book_updates.ts_exchange` | Use `ts_recv`; it lags the exchange by a median of about 0.1 s |
| 8 | Prices and quantities stored as text; order book levels as JSON text | `trades`, `book_updates` | Convert before use (the scripts do) |

**Watch out for this (it's not a data error):**
- **Tick sizes differ by exchange.** BTC/USDC moves in 0.01 steps on Binance and 0.10 steps on Bybit, KuCoin and OKX. Compare spreads in bps or in ticks, not in raw cents.
- **Spreads sit at one tick most of the time on liquid pairs.** The median doesn't move, so use the mean and the share of time wider than one tick.
- **Illiquid pairs can go up to 16 minutes without a trade** (for example KuCoin SOL/USDC) while the order book keeps updating. That's a quiet market, not missing data.

**What is clean:**
- No duplicate trade IDs, no missing prices, and no empty or crossed books.
- On 27, 28 and 29 Oct no pair's order book is silent for 60 s or more. The longest pause is 21 s.
- The baseline used in the scripts (20, 21, 23, 27 and 28 Oct, the normal weekdays from the proposal) avoids every gap above.

## Key findings

Hack windows (UTC): start 29 Oct 20:05; freezes until about 22:30; withdrawals reopened 1 Nov from 06:00, bitcoin network first (press reports). Every comparison uses the same time of day on the baseline days.

**Spread** ([02_spread_volume.R](R/02_spread_volume.R), [03_btc_usdc_spread_ticks.R](R/03_btc_usdc_spread_ticks.R))
- **Before 20:05 on 29 Oct spreads were normal** (about 1.0–1.4× baseline). There's no sign that the market saw it coming.
- **From 20:05 to 22:30 spreads widened almost everywhere.** The widening was strongest on the smaller exchanges and the USDC pairs:
  - KuCoin BTC/USDC 31×, KuCoin ETH/USDC 21×, Binance BTC/USDC 10×.
  - Binance ETH/USDT, the deepest market, widened only 1.3×, even though the hack hit Binance.
- **BTC/USDC in ticks:** normally at one tick 94–99% of the time. During the hack only 50% (KuCoin) to 91% (Binance) of the time, with the mean spread 4–27× wider.
- **A second wave came around 00:00–02:00 UTC on 30 Oct.** Spreads stayed elevated through 30 Oct.
- **Spreads were back near normal by 31 Oct, about a day before withdrawals reopened.** The reopening on 1 Nov shows no visible effect on spreads. The exception is KuCoin SOL/USDC, still 1.85× on 2 Nov.

**Trading volume** ([02_spread_volume.R](R/02_spread_volume.R))
- **Volume was normal before the hack.**
- **From 20:05 to 22:30 turnover was 2.5–22× baseline, highest in ETH pairs.**
  - KuCoin ETH/USDT 22×, Bybit and OKX ETH/USDC about 21×, Binance ETH/USDT 7×.
  - Peak: Binance ETH/USDT traded $88.8 M in the 20:40 bin, against $2.0 M on a normal day (44×).
- **Selling dominated on Binance ETH/USDT.** The taker-buy share fell from 55% to 43%.
- **Turnover stayed 2–10× higher after 22:30 and on 30 Oct.** It was below normal on 31 Oct and 1 Nov, which is a weekend.

**Caveats**
- The baseline contains only weekdays, so the weekend (31 Oct and 1 Nov) can't be compared directly.
- Binance SOL/USDC turnover was already about 4.5× higher before the hack and stayed high. That looks unrelated to the hack, so leave it out of the event analysis.
- The hack and withdrawal times come from press reports. Check them against Binance's own announcements before the report.

Figures: `figures/04`–`08`. Tables: `tables/*.csv`.

## Running the scripts

- Put the data in `./data` (as `data/<table>/date=YYYY-MM-DD/part-0.parquet`), or set `MM_DATA_DIR`.
- Run the scripts from the repository root in RStudio or PowerShell, for example `Rscript R/02_spread_volume.R`. Starting R from Git Bash crashed during testing.
- The first run reads the whole order book (about 6 minutes). After that, 1-minute panels are cached in `data/derived/`, so later runs take seconds.

## Alternative data source

CryptoHFTData offers free order book data: <https://www.cryptohftdata.com/datasets/binance-orderbook-data>.
- **Exchanges:** Binance, Bybit, OKX, Kraken, Bitget and Hyperliquid (spot and futures). **Not KuCoin.**
- **Content:** level 2 (total quantity per price level), parquet. Binance history from 28 Jun 2025.
- **Access:** free; without an account, 60 file requests per minute (`pip install cryptohftdata`).

**The data is not hourly; only the files are.** Each file holds one symbol for one UTC hour: usually a book snapshot at hh:00:00, then incremental updates (only the levels that changed).

We downloaded spot ETH/USDT for the hack hour (29 Oct 2026, 20:00–21:00 UTC) on every exchange except Hyperliquid. All of them have data for that hour.

| Exchange | Snapshot at 20:00 (levels per side) | Update messages in the hour | Time between updates (median / max) | Changed levels per message |
|---|---|---|---|---|
| Binance | whole book (~20,000) | 36,000 | 100 ms / 0.4 s | 81 |
| Bybit | 50 | 145,000 | 20 ms / 0.6 s | 13 |
| OKX | 400 | 36,000 | 100 ms / 0.6 s | 58 |
| Bitget | 500 | 39,000 | ~100 ms / 0.7 s | 37 |
| Kraken | none | 707,000 | every change (median < 1 ms) / 0.4 s | 1.5 |

For comparison, our own collector logs Binance ETH/USDT every 100 ms as well, with the top 20 levels in every row (35,000 rows in the same hour). Over the whole of 29 Oct, the Binance file has no breaks in the update IDs.

**Caveats**
- The book has to be rebuilt from the snapshot plus the updates, which takes more work than our ready-made top-20 rows.
- Kraken spot never writes an hourly snapshot (their documentation says so, and the hack hour has none), so you have to replay from an earlier point. On Kraken the main ETH market is ETH/USD; ETH/USDT is a side market.

**It also fills our gaps.** We downloaded the hours where our own collector has no order book:

| Hour (UTC) | Our data | Binance | Bybit | OKX |
|---|---|---|---|---|
| 22 Oct, 12:00 | no book file that day | complete, longest pause 0.4 s | complete, 1.9 s | complete, 1.1 s |
| 26 Oct, 03:00 | collector down (9 h outage) | complete, 0.4 s | complete, 1.1 s | complete, 0.7 s |

### Verdict: a useful data source with better data quality

For the exchanges it covers, CryptoHFTData is the better data source:
- **More complete:** data exists where ours has gaps (22 Oct, 25/26 Oct). On 29 Oct the Binance file has no breaks in the update IDs, and its longest pause is 0.6 s against 2.3 s in ours.
- **At least as fast:** 100 ms on Binance, OKX and Bitget, 20 ms on Bybit, and every single change on Kraken.
- **Deeper:** 50 levels up to the whole book, instead of our top 20. That makes depth and the weighted spread s(q) for large orders possible.
- **More exchanges:** Kraken and Bitget in addition to Binance, Bybit and OKX.
- **Free,** with a documented schema and a Python SDK.

What it does **not** have is KuCoin, the exchange with the biggest spread effects in our data. It also needs more processing, because the book has to be rebuilt from snapshot plus updates.

**Recommendation:**
- Use CryptoHFTData as the main source for Binance, Bybit and OKX. Rebuild the book and check it against our top-20 rows for 27–29 Oct.
- Add Kraken and Bitget if we want more exchanges.
- Keep our own collector data only for KuCoin.
