"""
download_web_data.py
Download order book and trade data from CryptoHFTData (https://www.cryptohftdata.com)
for Binance, Bybit and OKX spot into ./data_web.

Settings: edit the block below, or override them on the command line, e.g.
    python download/download_web_data.py --start 2026-10-28 --end 2026-10-30
    python download/download_web_data.py --exchanges okx --data-types trades --dry-run

Storage format: the original hourly Parquet files (zstd compressed), unchanged, in
Hive-style folders that R (arrow::open_dataset), DuckDB and polars read directly:
    data_web/exchange=binance_spot/data_type=orderbook/date=2026-10-29/hour=20/ETHUSDT.parquet

Re-running is safe: files that are already complete are skipped, so an interrupted
download simply continues.

Speed: without an API key the server allows 60 files per minute, so the default
selection (thousands of files) takes hours. A free account removes the limit:
put the key in the file .env in the repository root (CRYPTOHFTDATA_API_KEY=...,
see .env.example). .env is in .gitignore and is never committed. An environment
variable of the same name takes precedence over .env.

Run from the repository root.
"""

import argparse
import os
import sys
from pathlib import Path

from cryptohftdata import CryptoHFTDataClient

# ---- Settings -----------------------------------------------------------------

START_DATE = "2026-10-20"   # first day, inclusive (UTC)
END_DATE   = "2026-11-02"   # last day, inclusive (UTC)

EXCHANGES  = ["binance", "bybit", "okx"]
PAIRS      = ["BTC/USDT", "ETH/USDT", "SOL/USDC"]   # same pairs as our own collector
DATA_TYPES = ["orderbook", "trades"]

DEST = "data_web"

# CryptoHFTData names: exchange id (spot market) and how the exchange writes a pair
EXCHANGE_IDS = {"binance": "binance_spot", "bybit": "bybit_spot", "okx": "okx_spot"}
SYMBOL_FORMAT = {
    "binance": lambda base, quote: f"{base}{quote}",    # ETHUSDT
    "bybit":   lambda base, quote: f"{base}{quote}",    # ETHUSDT
    "okx":     lambda base, quote: f"{base}-{quote}",   # ETH-USDT
}

ENV_FILE = Path(__file__).resolve().parent.parent / ".env"   # repository root

# --------------------------------------------------------------------------------


def load_env(path):
    """Read KEY=value lines from a .env file into os.environ (existing variables win)."""
    if not path.exists():
        return
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key, value = key.strip(), value.strip().strip('"').strip("'")
        if value:
            os.environ.setdefault(key, value)


def parse_args():
    p = argparse.ArgumentParser(description="Download CryptoHFTData order books and trades.")
    p.add_argument("--start", default=START_DATE, help="first day, YYYY-MM-DD (default %(default)s)")
    p.add_argument("--end", default=END_DATE, help="last day, YYYY-MM-DD (default %(default)s)")
    p.add_argument("--exchanges", nargs="+", default=EXCHANGES, choices=sorted(EXCHANGE_IDS))
    p.add_argument("--pairs", nargs="+", default=PAIRS, help="e.g. ETH/USDT BTC/USDC")
    p.add_argument("--data-types", nargs="+", default=DATA_TYPES, choices=["orderbook", "trades"])
    p.add_argument("--dest", default=DEST, help="output folder (default %(default)s)")
    p.add_argument("--dry-run", action="store_true", help="only show what would be downloaded")
    return p.parse_args()


def main():
    args = parse_args()
    dest = Path(args.dest)
    load_env(ENV_FILE)
    api_key = os.environ.get("CRYPTOHFTDATA_API_KEY") or None
    if api_key is None:
        print(f"No CRYPTOHFTDATA_API_KEY (in {ENV_FILE} or the environment): "
              "free tier, 60 files per minute.\n")
    else:
        print(f"API key found (...{api_key[-4:]}): no rate limit.\n")

    totals = {"files": 0, "bytes": 0, "skipped": 0, "planned": 0}
    failed = []
    with CryptoHFTDataClient(api_key=api_key) as client:
        for exchange in args.exchanges:
            symbols = [SYMBOL_FORMAT[exchange](*pair.upper().split("/")) for pair in args.pairs]
            print(f"== {exchange}: {', '.join(symbols)} | {', '.join(args.data_types)} | "
                  f"{args.start} to {args.end}")
            result = client.download_bulk(
                exchange=EXCHANGE_IDS[exchange],
                data_type=args.data_types,
                start=args.start,
                end=args.end,
                symbols=symbols,
                dest=dest,
                layout="hive",        # exchange=/data_type=/date=/hour= folders
                decompress=True,      # always plain .parquet, readable by R and DuckDB
                dry_run=args.dry_run,
                confirm=True,         # no interactive prompt
            )
            totals["planned"] += result.planned_files
            if args.dry_run:
                print(f"   would download {result.planned_files} files\n")
                continue
            totals["files"] += result.files
            totals["bytes"] += result.bytes
            totals["skipped"] += result.skipped
            failed += [{"exchange": exchange, **f} for f in result.failed]
            print(f"   downloaded {result.files} files ({result.bytes / 1e6:.0f} MB), "
                  f"skipped {result.skipped} (already there or not published), "
                  f"failed {len(result.failed)}, {result.elapsed_seconds / 60:.1f} min\n")

    if args.dry_run:
        print(f"Dry run: {totals['planned']} files planned in total. Nothing was downloaded.")
        return 0
    print(f"Done: {totals['files']} files, {totals['bytes'] / 1e9:.2f} GB in {dest.resolve()}, "
          f"{totals['skipped']} skipped, {len(failed)} failed.")
    for f in failed:
        print("   FAILED:", f)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
