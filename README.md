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

## Run notes

- `run-20261204T201744Z`, T4: the unregistered account was stopped as planned.
  - The transaction failed on the Sovereign (status `0x0`); nothing was locked and nothing was minted on the public chain.
  - The revert code was `0x7c5e32d0` = `RNUserGovernanceV1__PrivateAddressNotMapped()`, not the `RaylsApp__UserNotRegistered` named in PLAN.md.
  - Reason: the `onlyRegisteredUsers` modifier asks the user-governance contract first, and that contract reverts for an address that was never mapped. `RaylsApp__UserNotRegistered` is only reached for an address that is mapped but not approved. Source: [RaylsApp.sol](https://github.com/raylsnetwork/rayls-sovereign-contracts/blob/main/src/rayls-protocol-sdk/RaylsApp.sol) (`onlyRegisteredUsers`) and [RNUserGovernanceV1.sol](https://github.com/raylsnetwork/rayls-sovereign-contracts/blob/main/src/rayls-node/rayls-privacy-node/RNUserGovernanceV1.sol) (`checkUserIsApprovedByPrivateAddress`).
  - The script now records whatever revert data comes back.

## Scope

This is the CLI's single-host demo stack, not a production deployment. See "What this does not test" in [PLAN.md](PLAN.md).
