"""Fetch a Yahoo chart and keep just the data that the widget plots."""

import json
import subprocess
import sys


def main(url):
    response = subprocess.run(
        [
            "curl", "-fsSL", "--compressed", "--connect-timeout", "4", "--max-time", "9",
            "--max-filesize", "4194304", "-A", "Mozilla/5.0", url,
        ],
        stdout=subprocess.PIPE,
        check=True,
    )
    result = json.loads(response.stdout)["chart"]["result"][0]
    points = {
        "meta": {"dataGranularity": result.get("meta", {}).get("dataGranularity")},
        "timestamp": result["timestamp"],
        "indicators": {"quote": [{"close": result["indicators"]["quote"][0]["close"]}]},
    }
    json.dump({"chart": {"result": [points]}}, sys.stdout, separators=(",", ":"))


if __name__ == "__main__":
    try:
        main(sys.argv[1])
    except (OSError, subprocess.CalledProcessError, ValueError, KeyError, IndexError, TypeError):
        sys.exit(1)
