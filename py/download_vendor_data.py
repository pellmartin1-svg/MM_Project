"""
Download CryptoHFTData files (Binance Spot) to disk, without loading them into memory.

Usage (Terminal, from any folder):
    export CRYPTOHFTDATA_API_KEY="<your key>"          # key stays out of the file
    python3 download_vendor_data.py trades    --dry-run   # only list what would be downloaded
    python3 download_vendor_data.py trades
    python3 download_vendor_data.py orderbook --dry-run
    python3 download_vendor_data.py orderbook

Files land in <dest>/ as parquet (one file per symbol and UTC hour, 24 per day).
The SDK downloads whole UTC days only; hours cannot be selected.
Run it again after an interruption: check the --dry-run output for what is still missing.
"""
import argparse
import os
import sys
from pathlib import Path

from cryptohftdata import CryptoHFTDataClient

EXCHANGE = "binance_spot"
SYMBOLS = ["ETHUSDT", "ETHUSDC", "BTCUSDC", "SOLUSDC"]
RANGES = {                       # inclusive, UTC dates
    "trades":    ("2026-10-26", "2026-10-30"),
    "orderbook": ("2026-10-27", "2026-10-30"),
}
DEFAULT_DEST = Path.home() / "Desktop" / "MM Project Data" / "vendor"

p = argparse.ArgumentParser()
p.add_argument("data_type", choices=["trades", "orderbook"])
p.add_argument("--start")
p.add_argument("--end")
p.add_argument("--symbols", nargs="+", default=SYMBOLS)
p.add_argument("--dest", default=str(DEFAULT_DEST))
p.add_argument("--dry-run", action="store_true", help="only report, download nothing")
p.add_argument("--workers", type=int, default=8)
a = p.parse_args()

key = os.environ.get("CRYPTOHFTDATA_API_KEY")
if not key:
    sys.exit('Set your key first:  export CRYPTOHFTDATA_API_KEY="..."')

start = a.start or RANGES[a.data_type][0]
end = a.end or RANGES[a.data_type][1]
print(f"{a.data_type}: {EXCHANGE} {a.symbols} {start} .. {end} -> {a.dest}")

with CryptoHFTDataClient(api_key=key) as client:
    result = client.download_bulk(
        exchange=EXCHANGE,
        data_type=a.data_type,
        start=start,
        end=end,
        symbols=a.symbols,
        dest=a.dest,
        max_workers=a.workers,
        dry_run=a.dry_run,
        confirm=True,            # do not stop at the large-download prompt
    )
print(result)
