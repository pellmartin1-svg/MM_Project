# MM_Project: Liquidity under stress

Market Microstructure group project (WU Vienna, WS 2026/27). Question: after the Binance hack of 29 Oct 2026, did spreads widen because of adverse selection (Glosten-Milgrom) or because of inventory risk (Ho-Stoll)?

## Setup after cloning

1. **R packages:** `install.packages(c("arrow", "dplyr", "tidyr", "ggplot2"))`
2. **Our own data** (not in git): copy the folder contents to `data/`, so the files sit at `data/<table>/date=YYYY-MM-DD/part-0.parquet`.
3. **Python, for the downloader** (in PowerShell, from the repo root):
   ```powershell
   python -m venv .venv
   .venv\Scripts\python -m pip install -r download\requirements.txt
   copy .env.example .env   # then put your free CryptoHFTData key into .env
   ```
4. **Download the web data** (optional, see [download/README.md](download/README.md)):
   ```powershell
   .venv\Scripts\python download\download_web_data.py --start 2026-10-19 --end 2026-11-08
   ```

Run the R scripts from the repo root in RStudio or PowerShell, for example `Rscript R/02_spread_volume.R`. Don't use Git Bash: R crashed when started from it.

## What's where

| Path | Content |
|---|---|
| `R/01_first_look.R` | First look: inventory, collector stability, hack-day turnover. Needs `Sys.setenv(MM_DATA_DIR = "data")` first |
| `R/02_spread_volume.R` | Spread and turnover around the hack vs. baseline → `figures/04–07`, `tables/` |
| `R/03_btc_usdc_spread_ticks.R` | BTC/USDC spread in cents/ticks over the whole period → `figures/08` |
| `download/` | Downloader for CryptoHFTData (Binance, Bybit, OKX) → `data_web/` |
| `DATA_AND_FINDINGS.md` | Data errors, results, comparison with CryptoHFTData |
| `slides/proposal_deck.html` | Proposal deck (open in a browser) |

Ignored by git: `data/`, `data_web/`, `.venv/`, `.env`.

## Findings in brief

- **Data gaps in our own data:** no order book on 22 Oct, and a 9-hour collector outage on 25/26 Oct. The baseline days (20, 21, 23, 27, 28 Oct) are clean.
- **Spread:** normal until 20:05 UTC on 29 Oct, then 1.3× (Binance ETH/USDT) to 31× (KuCoin BTC/USDC) wider, strongest on small exchanges and USDC pairs. Back to normal by 31 Oct.
- **Volume:** 2.5–22× normal during the hack, mostly ETH, with net selling.
- **CryptoHFTData** is the better source for Binance, Bybit and OKX: complete where ours has gaps, at least as fast, deeper books. It has no KuCoin.

Details: [DATA_AND_FINDINGS.md](DATA_AND_FINDINGS.md).
