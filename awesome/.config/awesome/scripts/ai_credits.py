#!/usr/bin/env python3
"""Read Codex and Claude Code account usage without printing or storing credentials."""

import datetime as dt
import json
import os
import select
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path


def codex_rpc_read():
	configured = os.environ.get("CODEX_CLI")
	candidates = (
		configured,
		shutil.which("codex"),
		str(Path.home() / ".local" / "share" / "fnm" / "aliases" / "default" / "bin" / "codex"),
	)
	command = next((str(Path(path).expanduser()) for path in candidates if path and Path(path).expanduser().is_file()), None)
	if not command:
		raise RuntimeError("Codex CLI was not found")
	command_path = Path(command).resolve()
	if command_path.suffix == ".js":
		native = command_path.parent.parent / "node_modules" / "@openai" / "codex-linux-x64" / "vendor" / "x86_64-unknown-linux-musl" / "bin" / "codex"
		if native.is_file():
			command = str(native)

	process = subprocess.Popen(
		[command, "app-server", "--stdio"],
		stdin=subprocess.PIPE,
		stdout=subprocess.PIPE,
		stderr=subprocess.DEVNULL,
		bufsize=0,
	)
	buffer = b""

	def send(message):
		process.stdin.write(json.dumps(message, separators=(",", ":")).encode() + b"\n")
		process.stdin.flush()

	def read_line(deadline):
		nonlocal buffer
		while b"\n" not in buffer:
			remaining = deadline - time.monotonic()
			if remaining <= 0 or not select.select([process.stdout], [], [], max(0, remaining))[0]:
				raise TimeoutError("Codex usage request timed out")
			chunk = os.read(process.stdout.fileno(), 65536)
			if not chunk:
				raise RuntimeError("Codex app-server closed its output")
			buffer += chunk
		line, buffer = buffer.split(b"\n", 1)
		return line

	def request(request_id, method, params=None):
		message = {"id": request_id, "method": method}
		if params is not None:
			message["params"] = params
		send(message)
		deadline = time.monotonic() + 20
		while True:
			try:
				response = json.loads(read_line(deadline))
			except json.JSONDecodeError:
				continue
			if response.get("id") == request_id:
				if "error" in response:
					error = response["error"]
					message = error.get("message") if isinstance(error, dict) else None
					raise RuntimeError(message or "Codex usage request failed")
				return response.get("result") or {}

	try:
		request(0, "initialize", {
			"clientInfo": {"name": "awesome-ai-credits", "title": "Awesome AI Credits", "version": "1.0.0"},
			"capabilities": {"experimentalApi": True},
		})
		send({"method": "initialized"})
		return request(1, "account/rateLimits/read", {})
	finally:
		if process.stdin:
			process.stdin.close()
		try:
			process.wait(timeout=2)
		except subprocess.TimeoutExpired:
			process.kill()
			process.wait()


def window_label(duration, fallback):
	minutes = number(duration)
	if minutes is None:
		return fallback
	if minutes >= 10080:
		return str(max(1, round(minutes / 1440))) + "d"
	if minutes >= 60:
		return str(max(1, round(minutes / 60))) + "h"
	return str(max(1, round(minutes))) + "m"


def number(value):
	try:
		result = float(value)
		return result if result == result and abs(result) != float("inf") else None
	except (TypeError, ValueError):
		return None


def codex_usage():
	try:
		data = codex_rpc_read()
		snapshot = (data.get("rateLimitsByLimitId") or {}).get("codex") or data.get("rateLimits") or {}
		windows = []
		for key, fallback in (("primary", "current"), ("secondary", "next")):
			window = snapshot.get(key)
			if not isinstance(window, dict):
				continue
			used = number(window.get("usedPercent"))
			if used is None:
				continue
			windows.append({
				"label": window_label(window.get("windowDurationMins"), fallback),
				"used_percent": used,
				"resets_at": number(window.get("resetsAt")),
			})
		credits = snapshot.get("credits")
		credit_info = None
		if isinstance(credits, dict):
			credit_info = {
				"unlimited": bool(credits.get("unlimited")),
				"balance": credits.get("balance") if isinstance(credits.get("balance"), str) else None,
			}
		reset_credits = data.get("rateLimitResetCredits")
		return {
			"id": "codex",
			"ok": True,
			"plan": (snapshot.get("planType") or "").replace("_", " ").title() or None,
			"windows": windows,
			"credits": credit_info,
			"reset_credits": reset_credits.get("availableCount") if isinstance(reset_credits, dict) else None,
		}
	except Exception as error:
		message = str(error).strip() or "Codex usage request failed"
		return {"id": "codex", "ok": False, "error": "Codex unavailable · " + message}


def parse_timestamp(value):
	if isinstance(value, (int, float)):
		return int(value)
	if isinstance(value, str):
		try:
			parsed = dt.datetime.fromisoformat(value.replace("Z", "+00:00"))
			if parsed.tzinfo is None:
				parsed = parsed.replace(tzinfo=dt.timezone.utc)
			return int(parsed.timestamp())
		except ValueError:
			return None
	return None


def claude_usage():
	retry_file = Path.home() / ".cache" / "awesome-ai-credits" / "claude-retry-after"
	try:
		try:
			retry_at = int(retry_file.read_text(encoding="ascii").strip())
			if retry_at > time.time():
				return {"id": "claude", "ok": False, "error": "Usage rate limited · retrying later", "retry_after": retry_at - int(time.time())}
		except (OSError, ValueError):
			pass

		path = Path.home() / ".claude" / ".credentials.json"
		credentials = json.loads(path.read_text(encoding="utf-8"))
		oauth = credentials.get("claudeAiOauth") or {}
		token = oauth.get("accessToken")
		if not token:
			return {"id": "claude", "ok": False, "error": "Usage unavailable · check Claude Code sign-in"}

		request = urllib.request.Request(
			"https://api.anthropic.com/api/oauth/usage",
			headers={
				"Authorization": "Bearer " + token,
				"anthropic-beta": "oauth-2025-04-20",
			},
		)
		with urllib.request.urlopen(request, timeout=10) as response:
			data = json.loads(response.read().decode("utf-8"))
		retry_file.unlink(missing_ok=True)

		labels = (
			("five_hour", "5h"),
			("seven_day", "7d"),
			("seven_day_sonnet", "Sonnet 7d"),
			("seven_day_opus", "Opus 7d"),
			("seven_day_cowork", "Cowork 7d"),
		)
		windows = []
		for key, label in labels:
			period = data.get(key)
			if not isinstance(period, dict):
				continue
			used = number(period.get("utilization"))
			if used is None:
				continue
			windows.append({
				"label": label,
				"used_percent": used,
				"resets_at": parse_timestamp(period.get("resets_at")),
			})
		extra = data.get("extra_usage")
		extra_usage = None
		if isinstance(extra, dict):
			extra_usage = {
				"is_enabled": bool(extra.get("is_enabled")),
				"used_credits": extra.get("used_credits"),
				"monthly_limit": extra.get("monthly_limit"),
			}
		return {"id": "claude", "ok": True, "windows": windows, "extra_usage": extra_usage}
	except urllib.error.HTTPError as error:
		message = "Usage unavailable · refresh Claude Code sign-in" if error.code in (401, 403) else "Usage rate limited" if error.code == 429 else "Usage service unavailable (HTTP " + str(error.code) + ")"
		retry_after = number(error.headers.get("Retry-After")) if error.headers else None
		retry_after = max(300, int(retry_after or 0)) if error.code == 429 else 60
		if error.code == 429:
			try:
				retry_file.parent.mkdir(parents=True, exist_ok=True)
				retry_file.write_text(str(int(time.time()) + retry_after), encoding="ascii")
			except OSError:
				pass
		return {"id": "claude", "ok": False, "error": message, "retry_after": retry_after}
	except Exception as error:
		message = str(error).strip() or "Claude usage request failed"
		return {"id": "claude", "ok": False, "error": "Usage unavailable · " + message}


def main():
	result = {
		"updated_at": int(time.time()),
		"providers": [codex_usage(), claude_usage()],
	}
	sys.stdout.write(json.dumps(result, separators=(",", ":")))


if __name__ == "__main__":
	main()
