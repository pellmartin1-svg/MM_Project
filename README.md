# MM_Project: Liquidity under stress

Market Microstructure group project (WU Vienna, WS 2026/27). Question: after the Binance hack of 29 Oct 2026, did spreads widen because of adverse selection (Glosten-Milgrom) or because of inventory risk (Ho-Stoll)?

## Data we use

Order books and trades from [CryptoHFTData](https://www.cryptohftdata.com) (free; full-depth order book, 20–100 ms updates):

| | Setting |
|---|---|
| Exchanges | Binance spot, Bybit spot (others possible with `--exchanges`) |
| Tickers | BTCUSDT, ETHUSDT, SOLUSDT, XRPUSDT (USDT pairs only) |
| Period | 22 Oct – 5 Nov 2026: 7 days before and after the hack day (29 Oct, hack from 20:05 UTC) |
| Data | order book and trades, one Parquet file per exchange, symbol and UTC hour |

## Setup after cloning

1. **R packages:** `install.packages(c("arrow", "dplyr", "tidyr", "ggplot2"))`
2. **Python and the downloader**, from the repo root:
   ```
   python -m venv .venv
   .venv/bin/pip install -r py/requirements.txt          # Windows: .venv\Scripts\pip ...
   cp .env.example .env                                   # Windows: copy; then put your free API key into .env
   ```
3. **Download the data** (5,760 files, about 11 GB; with an API key roughly 20–30 minutes):
   ```
   .venv/bin/python py/download_vendor_data.py trades      # Windows: .venv\Scripts\python ...
   .venv/bin/python py/download_vendor_data.py orderbook
   ```
   - `--dry-run` only shows the plan.
   - Other dates, tickers or exchanges: `--start 2026-10-28 --end 2026-10-30 --symbols XRPUSDT --exchanges binance_spot`
   - An interrupted download continues where it stopped; finished files are skipped.

The data lands in `data/vendor/exchange=…/data_type=…/date=…/hour=…/SYMBOL.parquet`. Read it in R one folder per exchange and data type, for example `arrow::open_dataset("data/vendor/exchange=binance_spot/data_type=trades")`.

`data/`, `.venv/` and `.env` are ignored by git.

## What's where

- `py/download_vendor_data.py`: downloader (settings at the top of the file)
- `R/01_first_look.R`: first look at our own collector data (set `MM_DATA_DIR`)
- `slides/proposal_deck.html`: proposal deck (17 Dec 2026; open in a browser)
- `figures/`: charts
