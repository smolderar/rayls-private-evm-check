# Rayls Sovereign private EVM check

A reproducible check of a private EVM chain (Rayls Sovereign) and its route to the Rayls Public Chain testnet. It runs on a fresh GitHub Actions runner using the official `rayls` CLI ([raylsnetwork/rayls-sovereign-cli](https://github.com/raylsnetwork/rayls-sovereign-cli)).

The written answer and the video built on these runs (6 Dec 2026, UTC):
- Article: [What is a private EVM blockchain, and who offers one?](https://medium.com/@halfgamerar/what-is-a-private-evm-blockchain-and-who-offers-one-b63299116e4e) (Medium)
- Video: [What is a private EVM blockchain, and who offers one?](https://youtu.be/Wl-YbyIx9fE) (YouTube)

- Plan, written before the first run: [PLAN.md](PLAN.md). Its hash is recorded on the Rayls testnet: [results/plan-hash.txt](results/plan-hash.txt).
- Script: [scripts/run-checks.sh](scripts/run-checks.sh)
- Workflow: [.github/workflows/sovereign-check.yml](.github/workflows/sovereign-check.yml)
- Results: one folder per run in [results/](results/)
  - `results.env`: every measured value
  - `steps.log`: timestamps
  - raw logs, transaction receipts and RPC outputs
- Checker that re-derives every number from the raw files: [scripts/check_results.py](scripts/check_results.py). Latest output: [results/CHECK-REPORT.txt](results/CHECK-REPORT.txt).
- Tamper test: [scripts/tamper_test.sh](scripts/tamper_test.sh). Latest output: [results/TAMPER-TEST.txt](results/TAMPER-TEST.txt).

## Results so far

Each run starts a new Rayls Sovereign from zero, deploys fresh bridge contracts on the testnet and mints a new test token (DEMO_xxxxxx).

| Run (UTC) | T2 gasless tx | T4 never-registered account | T5 10 DEMO out | T6 4 DEMO back | Public supply = Sovereign locked | T7 Sovereign txs found on public RPC |
|---|---|---|---|---|---|---|
| 4 Dec 2026 19:28 | not run (script bug, fixed) | not run (script bug, fixed) | minted, seen by 7 s | unlocked | 100/100, 110/110, 106/106 | not run (script bug, fixed) |
| 4 Dec 2026 20:17 | status 1, gas price 0 | blocked, revert `0x7c5e32d0` | minted, seen by 4 s | unlocked | 100/100, 110/110, 106/106 | 0 of 165 |
| 5 Dec 2026 06:32 | status 1, gas price 0 | blocked, revert `0x7c5e32d0` | minted, seen by 7 s | unlocked | 100/100, 110/110, 106/106 | 0 of 165 |
| 5 Dec 2026 18:40 | status 1, gas price 0 | blocked, revert `0x7c5e32d0` | minted, seen by 4 s | unlocked | 100/100, 110/110, 106/106 | 0 of 165 |

"Seen by" is measured from the Sovereign block time to the first poll that saw the public balance (3-second polling). It is what this runner observed, not a guarantee.

## How to check the results yourself

```
git clone https://github.com/smolderar/rayls-private-evm-check
cd rayls-private-evm-check
python3 scripts/check_results.py      # re-derives every number, exit 1 on any mismatch
bash scripts/tamper_test.sh           # edits a copy of a run and confirms the checker catches it
```

Both use only the Python standard library and read only the saved files. Nothing talks to a network.

The checker compares `results.env` with the raw receipts and logs saved next to it:

- T1: the saved latest block has base fee 0, and the chain id differs from the public chain.
- T2: the receipt's sender is the fresh account, its status is 1 and its effective gas price is 0. The native balance is 0 before and after.
- T3, T5, T6: the public mirror supply equals the amount locked on the Sovereign at all three checkpoints.
  - T5: the public `Transfer` log shows a mint of exactly 10 DEMO to the test wallet.
  - T6: the receipt shows a burn of exactly 4 DEMO from the test wallet, and the Sovereign balance rises by exactly 4.
- T4: the transaction failed (status 0), the revert data is `0x7c5e32d0`, nothing was locked and nothing was minted.
- T7: the number of saved Sovereign hashes equals the number checked, and none was found on the public RPC. The controls must hold.
- The plan hash matches PLAN.md, and each run's `SHA256SUMS` matches its files.

## Evidence register

| Claim | Evidence file(s) | What it shows | What it does not show |
|---|---|---|---|
| The plan came before the results | `results/plan-hash.txt`, PLAN.md | The SHA-256 of PLAN.md is in a Rayls testnet transaction sent at 19:26:10 UTC on 4 Dec 2026, before the first full run. | Nothing about the chain itself. |
| A separate EVM chain with zero gas price | `T1-sovereign-latest-block.json`, `results.env` (T1_*) | Chain id 12345, base fee 0 and gas price 0 in the CLI's local profile. | The fee settings of a production node, which an operator configures. |
| An account with no native balance can transact | `T2-gasless-tx.json` | Status 1, effective gas price 0, native balance 0 before and after. | Any production fee policy. |
| Only registered users can bridge | `T4-unregistered-call.txt`, `T4-unregistered-tx.json` | Revert `0x7c5e32d0` from the user-governance contract, a failed transaction, nothing locked or minted. | How an operator registers and approves users (KYC is outside this test). |
| Out: lock on the Sovereign, mint on the public chain | `T5-teleport-tx.json`, `T5-mirror-transfer-logs.json` | 10 DEMO locked, 10 DEMO minted to the test wallet; public supply = Sovereign locked. | Delivery-time guarantees; these are single observations on a CI runner. |
| Back: burn on the public chain, unlock on the Sovereign | `T6-return-tx.json`, `results.env` (T6_*) | A burn of 4 on the public chain, 4 released on the Sovereign, supply 106 = locked 106. | Failure and revert paths other than the T4 registration check; these were not tested here. |
| Sovereign transactions do not appear on the public chain | `T7-sovereign-tx-hashes.txt`, `results.env` (T7_*) | 0 of 165 Sovereign transaction hashes were found by the public RPC. Controls: a public transaction is found on public and not on the Sovereign, and a Sovereign transaction is found on the Sovereign. | The bridge's own transactions on the public chain, which are public by design: the bridge contract deployments, the mint and the burn. |

## Rerun it yourself

1. Fork this repository.
2. Create a new test wallet. Never use a wallet that holds real funds.
3. Fund the test wallet with about 20 testnet USDr on the Rayls Public Chain testnet (chain id 7295799).
4. Add its private key as the repository secret `TESTNET_DEPLOYER_KEY`.
5. Actions → sovereign-check → Run workflow → `full-run`.

Each run deploys the bridge contracts on the testnet from your test wallet and funds the relayer addresses.

Measured cost was 14.24 testnet USDr per run (`wallet_usdr_before` minus `wallet_usdr_after`). Of that:
- about 11.69 is gas for the public-chain contract deploys (signer balance before and after, in `logs-contracts.txt`)
- 2.5 is 0.5 USDr sent to each of 5 relayer addresses created for that run
- about 0.05 is gas for the remaining transactions (relayer funding sends and the T6 burn)

## Manifests and reports

Since run `20261205T184035Z`, each full run's workflow does three things before it commits:

- It writes `check.txt`, `tamper-test.txt` and `SHA256SUMS` into the new run folder.
- It writes `SHA256SUMS` for any earlier run folder that has none. For the three earlier runs, these were made by the `20261205T184035Z` workflow from the files exactly as committed; Git history holds the originals.
- It refreshes [results/CHECK-REPORT.txt](results/CHECK-REPORT.txt) and [results/TAMPER-TEST.txt](results/TAMPER-TEST.txt) for all runs.

## Script changes after the first full run

PLAN.md is unchanged. Only the script was fixed:

- `run-20261204T192835Z`: T2 and T4 did not run.
  - The newer Foundry build wraps `cast wallet new --json` output in a `{"schema_version":1,...,"data":...}` envelope, so the fresh account came out empty.
  - The fresh accounts are now made from random keys with `cast wallet address`.
- T1 base fee and the T7 block scan now read blocks with a raw `eth_getBlockByNumber` call, for the same reason.
- The start-up wait now treats `kos-a` and `pubrelayer-a` as ready when they are running, because they have no Docker healthcheck. Before, it always waited the full 20 minutes.

## Run notes

- `run-20261204T201744Z` and later, T4: the never-registered account was blocked as planned.
  - The transaction failed on the Sovereign (status `0x0`); nothing was locked and nothing was minted on the public chain.
  - The revert code was `0x7c5e32d0` = `RNUserGovernanceV1__PrivateAddressNotMapped()`, not the `RaylsApp__UserNotRegistered` named in PLAN.md.
  - Reason: the `onlyRegisteredUsers` modifier asks the user-governance contract first, and that contract reverts for an address that was never mapped. `RaylsApp__UserNotRegistered` is only reached for an address that is mapped but not approved. Source: [RaylsApp.sol](https://github.com/raylsnetwork/rayls-sovereign-contracts/blob/ed8863885c8ed5d5d317d47a34c063907192687a/src/rayls-protocol-sdk/RaylsApp.sol) (`onlyRegisteredUsers`) and [RNUserGovernanceV1.sol](https://github.com/raylsnetwork/rayls-sovereign-contracts/blob/ed8863885c8ed5d5d317d47a34c063907192687a/src/rayls-node/rayls-privacy-node/RNUserGovernanceV1.sol) (`checkUserIsApprovedByPrivateAddress`), both at commit `ed88638`.
  - The script now records whatever revert data comes back.

## Scope

This is the CLI's default single-node setup, not a production deployment.

- The Sovereign runs as one node in the CLI's local development profile.
- The Rayls docs describe production networks as multi-validator committees ([consensus docs](https://github.com/raylsnetwork/rayls-sovereign-docs/blob/main/docs/learn/components/privacy-nodes/consensus.md)).

See "What this does not test" in [PLAN.md](PLAN.md).
