#!/usr/bin/python3
"""Send SIGTERM to the specific process selected in the System panel."""

import os
import signal
import sys
from pathlib import Path

pid, start = int(sys.argv[1]), sys.argv[2]
try:
    fd = os.pidfd_open(pid)
    try:
        stat = Path(f"/proc/{pid}/stat").read_text(errors="replace")
        if stat.rsplit(") ", 1)[1].split()[19] != start:
            sys.exit("Process already exited")
        signal.pidfd_send_signal(fd, signal.SIGTERM)
    finally:
        os.close(fd)
except (FileNotFoundError, ProcessLookupError):
    sys.exit("Process already exited")
except PermissionError:
    sys.exit("Permission denied")
except OSError as error:
    sys.exit(error.strerror or "Could not terminate process")
