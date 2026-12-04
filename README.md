# Rayls Sovereign private EVM check

A reproducible check of a private EVM chain (Rayls Sovereign) and its route to the Rayls Public Chain testnet. It runs on a fresh GitHub Actions runner using the official `rayls` CLI.

- Plan, written before the first run: [PLAN.md](PLAN.md). Its hash is recorded on the Rayls testnet: [results/plan-hash.txt](results/plan-hash.txt).
- Script: [scripts/run-checks.sh](scripts/run-checks.sh)
- Workflow: [.github/workflows/sovereign-check.yml](.github/workflows/sovereign-check.yml)
- Results: one folder per run in [results/](results/)
  - `results.env`: every measured value
  - `steps.log`: timestamps
  - raw logs and transaction JSON

## Rerun it yourself

1. Fork this repository.
2. Create a new test wallet. Never use a wallet that holds real funds.
3. Fund the test wallet with about 20 testnet USDr on the Rayls Public Chain testnet (chain id 7295799).
4. Add its private key as the repository secret `TESTNET_DEPLOYER_KEY`.
5. Actions → sovereign-check → Run workflow → `full-run`.

The run deploys the bridge contracts on the testnet from your test wallet and seeds the relayer wallet. The first full run spent 14.24 testnet USDr (see `wallet_usdr_before` and `wallet_usdr_after` in its `results.env`).

## Script changes after the first full run

PLAN.md is unchanged. Only the script was fixed:

- `run-20261204T192835Z`: T2 and T4 did not run.
  - The newer Foundry build wraps `cast wallet new --json` output in a `{"schema_version":1,...,"data":...}` envelope, so the fresh account came out empty.
  - The fresh accounts are now made from random keys with `cast wallet address`.
- T1 base fee and the T7 block scan now read blocks with a raw `eth_getBlockByNumber` call, for the same reason.
- The start-up wait now treats `kos-a` and `pubrelayer-a` as ready when they are running, because they have no Docker healthcheck. Before, it always waited the full 20 minutes.

## Scope

This is the CLI's single-host demo stack, not a production deployment. See "What this does not test" in [PLAN.md](PLAN.md).
