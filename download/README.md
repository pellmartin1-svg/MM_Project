# Downloader: CryptoHFTData

`download_web_data.py` downloads order books and trades (spot) from [CryptoHFTData](https://www.cryptohftdata.com) into `data_web/`.

## Use

Setup: see the main [README](../README.md). The API key goes into `.env` in the repo root (`CRYPTOHFTDATA_API_KEY=...`). A free key is available at <https://www.cryptohftdata.com/signup>. Without a key the limit is 60 files per minute, which takes hours.

```powershell
.venv\Scripts\python download\download_web_data.py --dry-run                              # only show what would be downloaded
.venv\Scripts\python download\download_web_data.py                                        # settings from the script
.venv\Scripts\python download\download_web_data.py --start 2026-10-19 --end 2026-11-08    # choose dates
.venv\Scripts\python download\download_web_data.py --exchanges okx --pairs ETH/USDT --data-types trades
```

- **Defaults** are at the top of the script: `START_DATE`, `END_DATE`, `EXCHANGES` (binance, bybit, okx), `PAIRS` (BTC/USDT, ETH/USDT, SOL/USDC), `DATA_TYPES` (orderbook, trades).
- **Interrupted?** Just start it again; files that are already there are skipped.
- **Size:** one busy day (29 Oct, all three exchanges and pairs) is 432 files, 1.1 GB, about 3 minutes with a key.

## Format

The original hourly Parquet files, unchanged:

```
data_web/exchange=binance_spot/data_type=orderbook/date=2026-10-29/hour=20/ETHUSDT.parquet
```

OKX writes pairs as `ETH-USDT`.

Read them in R one folder per exchange and data type (order book and trades have different columns):

```r
library(arrow); library(dplyr)
open_dataset("data_web/exchange=okx_spot/data_type=trades") |>
  filter(date == "2026-10-29", hour == 20L) |> collect()
```

- **Prices and quantities are text.** Use `as.numeric()`.
- **Times are in nanoseconds.**
- **The order book is not a ready-made book.** Each hour starts with a `snapshot`, followed by `update` rows (quantity 0 = level removed). You have to replay them in order to get best bid and ask.
