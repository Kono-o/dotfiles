#!/usr/bin/env python3
"""Read Codex, Claude Code, opencode and Antigravity usage without printing or storing credentials."""

import datetime as dt
import json
import os
import select
import shutil
import subprocess
import sys
import time
import re
import concurrent.futures as futures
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
		plan = claude_plan(oauth)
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
		return {"id": "claude", "ok": True, "plan": plan, "windows": windows, "extra_usage": extra_usage}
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


def claude_plan(oauth):
	"""The subscription's name only (e.g. "Max 20x"), never anything else from the file."""
	kind = oauth.get("subscriptionType")
	tier = oauth.get("rateLimitTier") or ""
	if not isinstance(kind, str) or not kind:
		return None
	name = kind.replace("_", " ").title()
	match = re.search(r"(\d+)x", tier if isinstance(tier, str) else "")
	return name + (" " + match.group(1) + "x" if match else "")


def opencode_usage():
	"""opencode has no quota: today's and this week's spend, steps and tokens, and the top model."""
	command = shutil.which("opencode") or str(Path.home() / ".opencode" / "bin" / "opencode")
	if not Path(command).is_file():
		return {"id": "opencode", "ok": False, "error": "opencode not installed"}

	def stats(days):
		out = subprocess.run([command, "stats", "--days", str(days), "--models", "--json"], capture_output=True,
			text=True, timeout=15, cwd=str(Path.home()))
		return json.loads(out.stdout)

	try:
		today, week = stats(0), stats(7)
		# steps per day for the last 7 days (oldest first), for the card's sparkline
		import datetime
		by_day = {a.get("date"): a.get("steps") or 0 for a in week.get("activity") or []}
		day0 = datetime.date.today()
		days = [by_day.get((day0 - datetime.timedelta(days=k)).isoformat(), 0) for k in range(6, -1, -1)]

		def period(label, data):
			tokens = data.get("tokens") or {}
			total = sum(number(tokens.get(k)) or 0 for k in ("input", "output", "reasoning"))
			return {"label": label, "cost": number(data.get("cost")) or 0, "steps": data.get("steps") or 0,
				"tokens": total, "sessions": data.get("sessions") or 0}

		models = week.get("models") or []
		steps = sum(m.get("steps") or 0 for m in models) or 1
		top = max(models, key=lambda m: m.get("steps") or 0) if models else None
		names = {"opencode": "Zen"}
		providers = sorted({names.get((m.get("model") or {}).get("providerID"), ((m.get("model") or {}).get("providerID") or "").title())
			for m in models if (m.get("model") or {}).get("providerID")})
		return {
			"id": "opencode", "ok": True,
			"plan": " + ".join(providers) or None,
			"periods": [period("today", today), period("7 days", week)],
			"days": days, "streak": week.get("streak") or 0,
			"top": {"model": (top.get("model") or {}).get("id"), "share": round(100 * (top.get("steps") or 0) / steps)} if top else None,
		}
	except Exception as error:
		return {"id": "opencode", "ok": False, "error": "opencode stats failed · " + (str(error).strip() or "no output")}


def antigravity_usage():
	"""Antigravity (agy) logs its quota lookups; read the latest outcome from there."""
	base = Path.home() / ".gemini" / "antigravity-cli"
	if not base.is_dir():
		return {"id": "antigravity", "ok": False, "error": "Antigravity not installed"}
	conversations = len(list((base / "conversations").glob("*"))) if (base / "conversations").is_dir() else 0
	logs = sorted((base / "log").glob("cli-*.log"))
	last_used = int(logs[-1].stat().st_mtime) if logs else None
	info = {"id": "antigravity", "conversations": conversations, "last_used": last_used}
	status = None
	for log in reversed(logs[-3:]):
		try:
			text = log.read_text(encoding="utf-8", errors="replace")
		except OSError:
			continue
		if "retrieveUserQuotaSummary" not in text and "quota summary" not in text:
			continue
		if "VALIDATION_REQUIRED" in text or "Verify your account" in text:
			status = "verify"
		elif "PERMISSION_DENIED" in text:
			status = "denied"
		fractions = [number(v) for v in re.findall(r'"remainingFraction"\s*:\s*([0-9.]+)', text)]
		fractions = [f for f in fractions if f is not None]
		if fractions:
			info.update({"ok": True, "windows": [{"label": "quota", "used_percent": 100 - 100 * min(fractions)}]})
			return info
		break
	if status == "verify":
		info.update({"ok": False, "error": "hidden · account needs verifying", "hint": "open agy and verify your Google account"})
	elif status == "denied":
		info.update({"ok": False, "error": "Quota request was refused", "hint": "sign in again with agy login"})
	else:
		info.update({"ok": False, "error": "No quota reported yet", "hint": "run agy once to fetch it"})
	return info


def main():
	jobs = (codex_usage, claude_usage, opencode_usage)
	if "--stream" in sys.argv:
		# one JSON line per provider, as each one finishes (the card fills in as they land)
		with futures.ThreadPoolExecutor(len(jobs)) as pool:
			for done in futures.as_completed([pool.submit(job) for job in jobs]):
				sys.stdout.write(json.dumps(done.result(), separators=(",", ":")) + "\n")
				sys.stdout.flush()
		return
	with futures.ThreadPoolExecutor(len(jobs)) as pool:
		providers = list(pool.map(lambda job: job(), jobs))
	result = {
		"updated_at": int(time.time()),
		"providers": providers,
	}
	sys.stdout.write(json.dumps(result, separators=(",", ":")))


if __name__ == "__main__":
	main()
