"""
Download CryptoHFTData files (spot order books and trades) to disk, without loading them into memory.

Usage (from the repository root; Windows: python instead of python3):
    python3 py/download_vendor_data.py trades    --dry-run   # only list what would be downloaded
    python3 py/download_vendor_data.py trades
    python3 py/download_vendor_data.py orderbook
    python3 py/download_vendor_data.py trades --symbols XRPUSDT --exchanges binance_spot

API key: put CRYPTOHFTDATA_API_KEY=<your key> into .env in the repository root (never committed),
or set it as an environment variable (export CRYPTOHFTDATA_API_KEY="..."), which takes precedence.

Defaults (agreed in the group): Binance and Bybit spot; BTC, ETH, SOL and XRP against USDT;
22 Oct to 5 Nov 2026, i.e. 7 days before and after the hack day (29 Oct).

Files land in data/vendor/ as parquet (one file per symbol and UTC hour, 24 per day):
    data/vendor/exchange=binance_spot/data_type=trades/date=2026-10-29/hour=20/ETHUSDT.parquet
The SDK downloads whole UTC days only; hours cannot be selected.
Run it again after an interruption: files that are already complete are skipped.
"""
import argparse
import os
import sys
from pathlib import Path

from cryptohftdata import CryptoHFTDataClient

REPO = Path(__file__).resolve().parent.parent

EXCHANGES = ["binance_spot", "bybit_spot"]
SYMBOLS = ["BTCUSDT", "ETHUSDT", "SOLUSDT", "XRPUSDT"]   # written as on Binance; converted per exchange
RANGES = {                       # inclusive, UTC dates
    "trades":    ("2026-10-22", "2026-11-05"),
    "orderbook": ("2026-10-22", "2026-11-05"),
}
DEFAULT_DEST = REPO / "data" / "vendor"


def symbol_for(exchange, symbol):
    """BTCUSDT -> the exchange's spelling: OKX BTC-USDT, Kraken BTC_USDT, others BTCUSDT."""
    sep = {"okx": "-", "kraken": "_"}.get(exchange.split("_")[0], "")
    for quote in ("USDT", "USDC", "USD"):
        if sep and symbol.endswith(quote) and len(symbol) > len(quote):
            return f"{symbol[:-len(quote)]}{sep}{quote}"
    return symbol


def load_env(path):
    """Read KEY=value lines from .env; an existing environment variable wins."""
    if path.exists():
        for line in path.read_text(encoding="utf-8").splitlines():
            if "=" in line and not line.strip().startswith("#"):
                k, v = line.split("=", 1)
                if v.strip():
                    os.environ.setdefault(k.strip(), v.strip().strip('"').strip("'"))


p = argparse.ArgumentParser()
p.add_argument("data_type", choices=["trades", "orderbook"])
p.add_argument("--start")
p.add_argument("--end")
p.add_argument("--exchanges", nargs="+", default=EXCHANGES,
               help="e.g. binance_spot bybit_spot okx_spot (default: %(default)s)")
p.add_argument("--symbols", nargs="+", default=SYMBOLS, help="Binance spelling, e.g. XRPUSDT")
p.add_argument("--dest", default=str(DEFAULT_DEST))
p.add_argument("--dry-run", action="store_true", help="only report, download nothing")
p.add_argument("--workers", type=int, default=8)
a = p.parse_args()

load_env(REPO / ".env")
key = os.environ.get("CRYPTOHFTDATA_API_KEY")
if not key:
    sys.exit("Set your key first: CRYPTOHFTDATA_API_KEY=... in .env (repository root) or as an environment variable")

start = a.start or RANGES[a.data_type][0]
end = a.end or RANGES[a.data_type][1]

failed = 0
with CryptoHFTDataClient(api_key=key) as client:
    for exchange in a.exchanges:
        symbols = [symbol_for(exchange, s) for s in a.symbols]
        print(f"{a.data_type}: {exchange} {symbols} {start} .. {end} -> {a.dest}")
        result = client.download_bulk(
            exchange=exchange,
            data_type=a.data_type,
            start=start,
            end=end,
            symbols=symbols,
            dest=a.dest,
            layout="hive",           # exchange=/data_type=/date=/hour= folders
            decompress=True,         # plain .parquet, readable by R and DuckDB
            max_workers=a.workers,
            dry_run=a.dry_run,
            confirm=True,            # do not stop at the large-download prompt
        )
        print(result)
        failed += len(result.failed)
sys.exit(1 if failed else 0)
