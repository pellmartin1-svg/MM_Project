# MM_Project: Liquidity under stress

Group project, Market Microstructure (WU Vienna, WS 2026/27).
Question: after the Binance hack of 29 Oct 2026, did spreads widen because of adverse selection (Glosten-Milgrom) or because of inventory risk (Ho-Stoll)?

## Contents
- `slides/proposal_deck.html`: proposal presentation (17 Dec 2026). Open in a browser; print to PDF with a 1920x1080 page size.
- `R/01_first_look.R`: first look at the data (inventory, collector stability, hack-day trades, slide 7 chart, turnover vs. baseline).
- `figures/`: charts produced by the script.

## Data
Not in the repo (too large). Set `MM_DATA_DIR` to the folder `MM Project Data`, or edit the path at the top of the script.

## Status of the R script
Sections 3-5 (trades, chart, turnover multiples) were tested on a CSV sample of Binance ETH/USDT and BTC/USDC trades; the results match the slide (peak 20:40 UTC, 46x baseline, price -4.5 %). The `arrow` parquet-reading part (sections 1-3 loading) could not be run in the authoring environment, so run it once and report errors.
