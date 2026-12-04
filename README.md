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
3. Fund the test wallet with about 6 testnet USDr on the Rayls Public Chain testnet (chain id 7295799).
4. Add its private key as the repository secret `TESTNET_DEPLOYER_KEY`.
5. Actions → sovereign-check → Run workflow → `full-run`.

The run deploys the bridge contracts on the testnet from your test wallet and seeds the relayer wallet. It spends roughly 5 testnet USDr.

## Scope

This is the CLI's single-host demo stack, not a production deployment. See "What this does not test" in [PLAN.md](PLAN.md).
