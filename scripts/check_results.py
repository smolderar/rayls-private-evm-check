#!/usr/bin/env python3
"""Re-derive every published number from the saved raw files.

Usage:
  python3 scripts/check_results.py                 # all runs in results/
  python3 scripts/check_results.py results/run-X   # one run

For each run it reads results.env AND the raw transaction receipts, logs and
RPC outputs saved next to it, and checks that they agree with each other and
with PLAN.md. It also checks the plan hash and, when present, the SHA256SUMS
manifest of each run folder. Exit code 1 if any check fails.

Standard library only. Nothing here talks to a network.
"""
import hashlib
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RESULTS = os.path.join(ROOT, "results")
SOVEREIGN_CHAIN_ID = 12345
PUBLIC_CHAIN_ID = 7295799
ANVIL0 = "0xf39fd6e51aad88f6f4ce6ab8827279cfffb92266"
TRANSFER_TOPIC = "0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"
ZERO_TOPIC = "0x" + "0" * 64
GOVERNANCE_NOT_MAPPED = "0x7c5e32d0"  # RNUserGovernanceV1__PrivateAddressNotMapped()
E18 = 10**18

fails = 0


def say(status, check, detail):
    global fails
    if status == "FAIL":
        fails += 1
    print(f"  {status:<8} {check:<34} {detail}")


def env(path):
    out = {}
    with open(path) as f:
        for line in f:
            line = line.rstrip("\n")
            if "=" not in line:
                continue
            k, v = line.split("=", 1)
            out[k] = re.sub(r" \[[^\]]*\]$", "", v).strip().strip('"')
    return out


def num(v):
    if v is None or v in ("", "none"):
        return None
    v = str(v).split()[0]
    return int(v, 16) if v.startswith("0x") else int(v)


def jload(path):
    try:
        with open(path) as f:
            txt = f.read().strip()
        data = json.loads(txt) if txt else None
    except (OSError, ValueError):
        return None
    # Newer Foundry builds wrap --json output as {"schema_version":1,...,"data":...}
    if isinstance(data, dict) and "schema_version" in data:
        data = data.get("data")
    return data


def topic_addr(t):
    return "0x" + t[-40:].lower()


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def check_plan():
    print("PLAN")
    p = os.path.join(RESULTS, "plan-hash.txt")
    if not os.path.exists(p):
        say("FAIL", "plan-hash.txt", "missing")
        return
    rec = env(p)
    actual = sha256(os.path.join(ROOT, "PLAN.md"))
    ok = actual == rec.get("plan_sha256")
    say("PASS" if ok else "FAIL", "PLAN.md sha256 = recorded hash", f"{actual[:12]}... recorded in tx {rec.get('tx', '')[:12]}... at {rec.get('utc')}")


def check_manifest(run):
    m = os.path.join(run, "SHA256SUMS")
    if not os.path.exists(m):
        say("SKIP", "manifest", "no SHA256SUMS in this run folder")
        return
    bad = []
    n = 0
    with open(m) as f:
        for line in f:
            if not line.strip():
                continue
            digest, name = line.split(None, 1)
            name = name.strip().lstrip("*")
            n += 1
            fp = os.path.join(run, name)
            if not os.path.exists(fp) or sha256(fp) != digest:
                bad.append(name)
    say("FAIL" if bad else "PASS", "SHA256SUMS", f"{n} files, mismatched: {', '.join(bad) if bad else 'none'}")


def check_run(run):
    name = os.path.basename(run)
    print(f"\n{name}")
    r = env(os.path.join(run, "results.env"))
    f = lambda n: os.path.join(run, n)
    wallet = r.get("test_wallet", "").lower()
    summary = {"run": name}

    # T1 chain facts
    blk = jload(f("T1-sovereign-latest-block.json"))
    cid = num(r.get("T1_sovereign_chain_id"))
    gp = num(r.get("T1_sovereign_gas_price"))
    bf = num(blk.get("baseFeePerGas")) if isinstance(blk, dict) else None
    ok = cid == SOVEREIGN_CHAIN_ID and cid != PUBLIC_CHAIN_ID and gp == 0 and bf in (0, None)
    say("PASS" if ok else "FAIL", "T1 separate chain, zero gas price", f"chain id {cid}, gas price {gp}, base fee {bf if bf is not None else 'not in saved block'}")

    # T3 official bridge test
    sup, lock = num(r.get("T3_mirror_total_supply")), num(r.get("T3_sov_locked_anvil0"))
    ok = r.get("T3_verify_exit") == "0" and sup == lock == 100 * E18
    say("PASS" if ok else "FAIL", "T3 verify: 100 minted = 100 locked", f"public supply {sup / E18 if sup else sup}, Sovereign locked {lock / E18 if lock else lock}")

    # T2 gasless transfer
    t2 = jload(f("T2-gasless-tx.json"))
    if not r.get("T2_fresh_account"):
        say("NOT RUN", "T2 gasless transfer", "fresh account was not created in this run (see README, script changes)")
        say("NOT RUN", "T4 unregistered account", "same reason")
    else:
        fresh = r["T2_fresh_account"].lower()
        ok = (isinstance(t2, dict) and t2.get("status") == "0x1" and num(t2.get("effectiveGasPrice")) == 0
              and (t2.get("from") or "").lower() == fresh and t2.get("transactionHash") == r.get("T2_gasless_tx")
              and num(r.get("T2_fresh_native_balance")) == 0 and num(r.get("T2_fresh_native_balance_after")) == 0
              and num(r.get("T2_receiver_demo_after")) == E18)
        say("PASS" if ok else "FAIL", "T2 zero-balance account sends", f"status {t2.get('status') if t2 else None}, effective gas price {num(t2.get('effectiveGasPrice')) if t2 else None}, native balance before/after {r.get('T2_fresh_native_balance')}/{r.get('T2_fresh_native_balance_after')}")

        # T4 unregistered teleport
        t4 = jload(f("T4-unregistered-tx.json"))
        try:
            call = open(f("T4-unregistered-call.txt")).read()
        except OSError:
            call = ""
        m = re.search(r'data: "(0x[0-9a-fA-F]+)"', call)
        revert = m.group(1).lower() if m else None
        ok = (isinstance(t4, dict) and t4.get("status") == "0x0" and (t4.get("from") or "").lower() == fresh
              and not t4.get("logs") and revert == GOVERNANCE_NOT_MAPPED
              and num(r.get("T4_fresh_locked_after")) == 0 and num(r.get("T4_mirror_balance_fresh")) == 0)
        say("PASS" if ok else "FAIL", "T4 unregistered teleport stopped", f"tx status {t4.get('status') if t4 else None}, revert {revert}, locked {r.get('T4_fresh_locked_after')}, public mirror balance {r.get('T4_mirror_balance_fresh')}")
        summary["t4_revert"] = revert

    # T5 registered teleport
    t5 = jload(f("T5-teleport-tx.json"))
    logs = jload(f("T5-mirror-transfer-logs.json")) or []
    mints = [l for l in logs if l["topics"][0] == TRANSFER_TOPIC and l["topics"][1] == ZERO_TOPIC
             and topic_addr(l["topics"][2]) == wallet and int(l["data"], 16) == 10 * E18]
    sup5, lock5, bal5 = num(r.get("T5_mirror_total_supply")), num(r.get("T5_sov_locked_anvil0")), num(r.get("T5_mirror_balance_wallet"))
    secs = None
    if r.get("T5_seen_unix") and r.get("T5_teleport_sov_time"):
        secs = num(r["T5_seen_unix"]) - num(r["T5_teleport_sov_time"])
    ok = (isinstance(t5, dict) and t5.get("status") == "0x1" and (t5.get("from") or "").lower() == ANVIL0
          and t5.get("blockNumber") == r.get("T5_teleport_sov_block") and len(mints) == 1
          and bal5 == 10 * E18 and sup5 == lock5 == 110 * E18)
    say("PASS" if ok else "FAIL", "T5 10 DEMO locked -> 10 minted", f"public mint tx {mints[0]['transactionHash'][:14] + '...' if mints else 'not found'}, supply {sup5 / E18 if sup5 else sup5} = locked {lock5 / E18 if lock5 else lock5}, seen by {secs} s after the Sovereign block (3 s polling)")
    summary["t5_secs"] = secs
    summary["t5_public_mint_tx"] = mints[0]["transactionHash"] if mints else None

    # T6 return path
    t6 = jload(f("T6-return-tx.json"))
    burns = []
    if isinstance(t6, dict):
        burns = [l for l in t6.get("logs", []) if l["topics"][0] == TRANSFER_TOPIC and topic_addr(l["topics"][1]) == wallet
                 and l["topics"][2] == ZERO_TOPIC and int(l["data"], 16) == 4 * E18]
    before = num(r.get("T6_sov_balance_anvil0_before"))
    after = num(r.get("T6_sov_balance_anvil0"))
    sup6, lock6, bal6 = num(r.get("T6_mirror_total_supply")), num(r.get("T6_sov_locked_anvil0")), num(r.get("T6_mirror_balance_wallet"))
    released = (after - (before or 0)) if after is not None else None
    ok = (isinstance(t6, dict) and t6.get("status") == "0x1" and (t6.get("from") or "").lower() == wallet
          and len(burns) == 1 and r.get("T6_unlocked") == "1" and released == 4 * E18
          and sup6 == lock6 == 106 * E18 and bal6 == 6 * E18)
    say("PASS" if ok else "FAIL", "T6 4 burned -> 4 unlocked", f"burn log {'found' if burns else 'missing'}, released {released / E18 if released else released}, supply {sup6 / E18 if sup6 else sup6} = locked {lock6 / E18 if lock6 else lock6}")

    # Backing invariant at every checkpoint
    pairs = [(sup, lock), (sup5, lock5), (sup6, lock6)]
    ok = all(a is not None and a == b for a, b in pairs)
    say("PASS" if ok else "FAIL", "public supply = Sovereign locked", " / ".join(f"{(a or 0) // E18}={(b or 0) // E18}" for a, b in pairs) + " (T3 / T5 / T6)")

    # T7 visibility
    try:
        hashes = [h.strip() for h in open(f("T7-sovereign-tx-hashes.txt")) if h.strip()]
    except OSError:
        hashes = []
    n_checked, n_found = num(r.get("T7_checked_on_public")), num(r.get("T7_found_on_public"))
    found_file = os.path.exists(f("T7-found-on-public.txt"))
    if not hashes:
        say("NOT RUN", "T7 Sovereign txs on public RPC", "no hashes saved in this run (see README, script changes)")
    else:
        ok = (n_checked == len(hashes) == num(r.get("T7_sovereign_tx_count")) and n_found == 0 and not found_file)
        say("PASS" if ok else "FAIL", "T7 Sovereign txs on public RPC", f"{len(hashes)} hashes saved, {n_checked} checked, {n_found} found")
    ctrl = (r.get("T7_control_public_tx_on_public") == "found" and r.get("T7_control_public_tx_on_sovereign") == "not-found"
            and r.get("T7_control_sov_tx_on_sovereign", "found") == "found")
    say("PASS" if ctrl else "FAIL", "T7 controls", f"public tx on public: {r.get('T7_control_public_tx_on_public')}, on Sovereign: {r.get('T7_control_public_tx_on_sovereign')}, Sovereign tx on Sovereign: {r.get('T7_control_sov_tx_on_sovereign', 'not recorded')}")
    summary["t7"] = f"{n_found}/{n_checked}" if hashes else "not run"

    # Cost
    try:
        cost = float(r["wallet_usdr_before"]) - float(r["wallet_usdr_after"])
        say("INFO", "test wallet USDr spent", f"{cost:.5f} (blocks {r.get('wallet_usdr_before_block')} -> {r.get('wallet_usdr_after_block')})")
        summary["usdr"] = round(cost, 5)
    except (KeyError, ValueError):
        pass
    check_manifest(run)
    return summary


def main():
    args = sys.argv[1:]
    runs = args or sorted(os.path.join(RESULTS, d) for d in os.listdir(RESULTS) if d.startswith("run-"))
    print("Rayls Sovereign private EVM check: results re-derived from saved files\n")
    check_plan()
    rows = [check_run(os.path.abspath(r)) for r in runs]
    print("\nSUMMARY")
    print(f"  {'run':<24} {'T5 seen by':<14} {'T7 found/checked':<17} {'T4 revert':<11} USDr spent")
    for s in rows:
        print(f"  {s['run']:<24} {str(s.get('t5_secs')) + ' s':<14} {s.get('t7', ''):<17} {str(s.get('t4_revert') or 'not run'):<11} {s.get('usdr', '')}")
    print(f"\n{'ALL CHECKS PASS' if fails == 0 else str(fails) + ' CHECK(S) FAILED'}")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
