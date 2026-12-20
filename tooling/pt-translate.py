#!/usr/bin/env python3
"""Traduz as strings pt-BR pendentes usando um pool de chaves com failover.

Reproduz o comportamento do plugin key-pool do DSH Go:
  - roda a lista de provedores em rodízio (round-robin);
  - 429/401/403/5xx colocam a entrada em cooldown e passam para a próxima;
  - preserva placeholders ICU ({nome}, {n, plural, ...}) — se o modelo estragar
    a estrutura, a string fica em inglês em vez de quebrar o build.

Uso:
  FREEPI_KEYS='["ak_...","ak_..."]' python3 tooling/pt-translate.py [--limit N] [--dry-run]
  FREEPI_KEYS pode ser uma lista JSON ou chaves separadas por vírgula/linha.

Saída: reescreve app/lib/l10n/parts/*_pt.arb e imprime um resumo.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PARTS = ROOT / "app" / "lib" / "l10n" / "parts"

FREEPI_BASE = "https://inference.freepi.ai/v1"
FREEPI_MODEL = "deepseek-v4.1-flash"
KILO_BASE = "https://api.kilo.ai/api/gateway"
KILO_MODEL = "kilo-auto/free"
MODEL = os.environ.get("PT_TRANSLATE_MODEL", FREEPI_MODEL)

COOLDOWN_BASE = 120          # s
COOLDOWN_MAX = 1800          # s
PER_ENTRY_TIMEOUT = 60       # s
BATCH = 40                   # chaves por requisição
MAX_KEYS_PER_REQUEST = 3     # tentativas por lote antes de desistir

SYSTEM_PROMPT = (
    "You translate user-interface strings of a mobile app from English to Brazilian Portuguese. "
    "Rules: translate only the value, never the key; keep every ICU placeholder untouched "
    "({name}, {count, plural, =1{...} other{...}}, {x, select, ...}) including their case labels; "
    "keep \\n, quotes and punctuation structure; be concise like Android UI copy; "
    "keep technical terms (plugin, MCP, SSH, token, host, prompt, API key) as-is; "
    "reply with a JSON object mapping key to translated string and nothing else."
)


def placeholder_signature(text: str) -> tuple:
    """Conjunto de nomes de variáveis e categorias de plural/select, para comparação."""
    names = tuple(sorted(set(re.findall(r"\{([A-Za-z_][A-Za-z0-9_]*)", text))))
    cases = tuple(sorted(set(re.findall(r"(?:=|)(zero|one|two|few|many|other)\s*\{", text))))
    return names, cases


class Pool:
    """Lista de entradas (base, model, key) com cooldown por entrada."""

    def __init__(self, entries):
        self.entries = entries
        self.cooldown: dict[int, float] = {}
        self.cursor = 0
        self.stats = {i: {"ok": 0, "fail": 0} for i in range(len(entries))}

    def available(self):
        now = time.time()
        order = []
        for i in range(len(self.entries)):
            idx = (self.cursor + i) % len(self.entries)
            if self.cooldown.get(idx, 0) <= now:
                order.append(idx)
        return order

    def park(self, idx: int, seconds: int):
        self.cooldown[idx] = time.time() + seconds
        self.stats[idx]["fail"] += 1

    def succeed(self, idx: int):
        self.cursor = (idx + 1) % len(self.entries)
        self.stats[idx]["ok"] += 1


def parse_keys(raw: str):
    raw = (raw or "").strip()
    if not raw:
        return []
    if raw.startswith("["):
        try:
            return [k for k in json.loads(raw) if isinstance(k, str) and k.strip()]
        except json.JSONDecodeError:
            pass
    return [k.strip() for k in re.split(r"[,\n]", raw) if k.strip()]


def call(entry, payload, timeout=PER_ENTRY_TIMEOUT):
    base, model, key = entry["base"], entry["model"], entry["key"]
    body = dict(payload, model=model)
    req = urllib.request.Request(
        base.rstrip("/") + "/chat/completions",
        data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json", "Authorization": "Bearer " + key},
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read())


def translate_batch(pool: Pool, items: dict[str, str]) -> dict[str, str]:
    """items: chave -> texto em inglês. Devolve chave -> tradução (só as válidas)."""
    user = json.dumps(items, ensure_ascii=False)
    payload = {
        "messages": [
            {"role": "system", "content": SYSTEM_PROMPT},
            {"role": "user", "content": user},
        ],
        "temperature": 0.2,
        "max_tokens": max(512, min(8000, len(user))),
    }
    for attempt in range(MAX_KEYS_PER_REQUEST):
        order = pool.available()
        if not order:
            print("  ! todas as chaves em cooldown; aguardando 60s", flush=True)
            time.sleep(60)
            continue
        for idx in order:
            entry = pool.entries[idx]
            try:
                out = call(entry, payload)
            except urllib.error.HTTPError as exc:
                code = exc.code
                if code in (401, 402, 403, 404, 408, 429, 500, 502, 503, 504):
                    pool.park(idx, min(COOLDOWN_MAX, COOLDOWN_BASE * (attempt + 1)))
                    print(f"  failover {entry['name']}: HTTP {code}", flush=True)
                    continue
                print(f"  erro definitivo {entry['name']}: HTTP {code}", flush=True)
                return {}
            except Exception as exc:  # timeout, DNS, TLS
                pool.park(idx, COOLDOWN_BASE)
                print(f"  failover {entry['name']}: {type(exc).__name__}", flush=True)
                continue

            pool.succeed(idx)
            text = ""
            try:
                text = out["choices"][0]["message"].get("content") or ""
            except (KeyError, IndexError):
                pass
            if not text.strip():
                print(f"  {entry['name']}: resposta vazia", flush=True)
                continue
            match = re.search(r"\{.*\}", text, re.S)
            if not match:
                print(f"  {entry['name']}: resposta sem JSON", flush=True)
                continue
            try:
                parsed = json.loads(match.group(0))
            except json.JSONDecodeError:
                print(f"  {entry['name']}: JSON inválido", flush=True)
                continue
            return {k: v for k, v in parsed.items() if isinstance(v, str)}
    return {}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--limit", type=int, default=0, help="máximo de strings a traduzir")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    freepi_keys = parse_keys(os.environ.get("FREEPI_KEYS", ""))
    kilo_keys = parse_keys(os.environ.get("KILO_KEYS", ""))

    entries = [{"name": f"freepi#{i + 1}", "base": FREEPI_BASE, "model": FREEPI_MODEL, "key": k}
               for i, k in enumerate(freepi_keys)]
    entries += [{"name": f"kilo#{i + 1}", "base": KILO_BASE, "model": KILO_MODEL, "key": k}
                for i, k in enumerate(kilo_keys)]
    if not entries:
        print("nenhuma chave em FREEPI_KEYS/KILO_KEYS; nada a fazer")
        return 0

    pool = Pool(entries)
    print(f"pool: {len(entries)} entrada(s) — "
          f"{len(freepi_keys)} freepi + {len(kilo_keys)} kilo")

    pending: list[tuple[Path, dict]] = []
    total_todo = 0
    for en_path in sorted(PARTS.glob("*_en.arb")):
        area = en_path.name[: -len("_en.arb")]
        pt_path = PARTS / f"{area}_pt.arb"
        en = json.loads(en_path.read_text())
        pt = json.loads(pt_path.read_text()) if pt_path.exists() else {"@@locale": "pt"}
        todo = {k: v for k, v in en.items()
                if not k.startswith("@") and isinstance(v, str) and pt.get(k) == v}
        total_todo += len(todo)
        if todo:
            pending.append((pt_path, {"en": en, "pt": pt, "todo": todo}))

    print(f"strings pendentes (iguais ao inglês): {total_todo}")
    if total_todo == 0 or args.dry_run:
        return 0

    done = 0
    for pt_path, state in pending:
        todo = state["todo"]
        keys = list(todo)[: args.limit - done if args.limit else len(todo)]
        for start in range(0, len(keys), BATCH):
            chunk = {k: todo[k] for k in keys[start:start + BATCH]}
            print(f"{pt_path.name}: {start + len(chunk)}/{len(keys)}", flush=True)
            result = translate_batch(pool, chunk)
            for k, translated in result.items():
                source = chunk.get(k)
                if source is None:
                    continue
                if placeholder_signature(source) != placeholder_signature(translated):
                    print(f"  ! placeholders divergentes em {k}; mantido em inglês", flush=True)
                    continue
                state["pt"][k] = translated
                done += 1
            pt_path.write_text(json.dumps(state["pt"], ensure_ascii=False, indent=2) + "\n")
            if args.limit and done >= args.limit:
                break
        if args.limit and done >= args.limit:
            break

    print(f"traduzidas: {done}")
    print("uso do pool: " + ", ".join(
        f"{pool.entries[i]['name']} ok={s['ok']} fail={s['fail']}" for i, s in pool.stats.items()))
    return 0 if done or total_todo == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
