# MM_Project: Liquidity under stress

Group project, Market Microstructure (WU Vienna, WS 2026/27).
Question: after the Binance hack of 29 Oct 2026, did spreads widen because of adverse selection (Glosten-Milgrom) or because of inventory risk (Ho-Stoll)?

## Contents
- `DATA_AND_FINDINGS.md`: data errors and gaps, and a short summary of what we found so far.
- `slides/proposal_deck.html`: proposal presentation (17 Dec 2026). Open in a browser; print to PDF with a 1920x1080 page size.
- `R/01_first_look.R`: first look at the data (inventory, collector stability, hack-day trades, slide 7 chart, turnover vs. baseline).
- `R/02_spread_volume.R`: quoted spread before/after the hack and turnover before/during the hack, each against a baseline of five normal weekdays (20, 21, 23, 27, 28 Oct). Reads `./data` by default; caches 1-minute panels in `data/derived/`.
- `R/03_btc_usdc_spread_ticks.R`: BTC/USDC quoted spread in cents and ticks over the whole period (tick = 1 cent on Binance, 10 cents on Bybit, KuCoin, OKX), with data gaps shaded and lines for the hack (29 Oct 20:05 UTC) and the reopening of withdrawals (1 Nov 06:00 UTC).
- `figures/`: charts produced by the scripts.
- `tables/`: CSV tables produced by `02_spread_volume.R`.

## Data
Not in the repo (too large). Set `MM_DATA_DIR` to the folder `MM Project Data`, or edit the path at the top of the script.

Our own collector data has gaps: no order book on 22 Oct, and a 9-hour outage on 25/26 Oct. A useful alternative with better data quality is [CryptoHFTData](https://www.cryptohftdata.com/datasets/binance-orderbook-data). It is free and has 20–100 ms order book updates and deeper books for Binance, Bybit, OKX, Kraken and Bitget, and it is complete in the hours where ours is missing. It has no KuCoin. Details and checks are in `DATA_AND_FINDINGS.md`.

## Status of the R script
Sections 3-5 (trades, chart, turnover multiples) were tested on a CSV sample of Binance ETH/USDT and BTC/USDC trades; the results match the slide (peak 20:40 UTC, 46x baseline, price -4.5 %). The `arrow` parquet-reading part (sections 1-3 loading) could not be run in the authoring environment, so run it once and report errors.
