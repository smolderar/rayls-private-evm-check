# Test plan: a private EVM chain (Rayls Sovereign) and its route to a public chain

Written before the first run. Its SHA-256 is recorded in a transaction on the Rayls Public Chain testnet (see `results/plan-hash.txt`) so the plan can be shown to predate the results.

## Question

What is a private EVM blockchain, and who offers one? This repository adds one first-hand check: it starts a private EVM chain (Rayls Sovereign, using the official `rayls` CLI from `raylsnetwork/rayls-sovereign-cli`) on a fresh GitHub Actions runner. It then tests what stays private, who can move assets out, and whether assets come back.

## Setup

- Runner: GitHub-hosted `ubuntu-24.04`, new for every run.
- Rayls Sovereign: `rayls init --public-chain rayls-testnet --no-blockscout`.
  - This is the default hub-less stack: one Sovereign node (Axyl, gasless dev profile) plus the public relayer and key service.
  - It is bridged to the Rayls Public Chain testnet (chain id 7295799).
  - The CLI commit and the image digests are recorded per run.
- Public-chain gas: paid in testnet USDr from a dedicated test wallet, held as a repository secret. No mainnet keys are used.
- Approved user on the Sovereign: the CLI's pre-registered demo account (the publicly known Anvil account #0), as used by `rayls verify public-chain`.

## Checks (each run)

| ID | Check | Expected result | Control |
|---|---|---|---|
| T1 | Chain id, client, base fee and gas price of the Sovereign | Separate chain id; base fee and gas price 0 | none |
| T2 | A fresh account with 0 native balance sends a token transfer at gas price 0 | Succeeds (gasless) | none |
| T3 | `rayls verify public-chain` (official test: 100 DEMO, Sovereign to public chain) | Mirror token minted on the public chain; Sovereign tokens locked | none |
| T4 | A fresh, unregistered account holding DEMO calls `teleportToPublicChain` | Reverts (expected `RaylsApp__UserNotRegistered`); nothing locked; nothing minted on the public chain | T5 (registered account) |
| T5 | The registered account teleports 10 DEMO to the test wallet | Mirror balance 10 on the public chain; locked amount +10 on the Sovereign; delivery time recorded | T4 |
| T6 | The test wallet burns 4 mirror tokens on the public chain (`teleportToPrivacyNode`) | 4 DEMO unlocked on the Sovereign; public supply −4 | none |
| T7 | Every Sovereign transaction hash in the scanned range is looked up on the public chain RPC | Not found | The public T6 transaction: found on the public chain, not found on the Sovereign |

## Runs

At least 3 runs, at different times and on different days (UTC). Each run is saved in `results/run-<UTC timestamp>/` with:
- the raw command output
- block numbers on both chains for every read
- transaction hashes
- tool versions

## What this does not test

- A bank's production deployment, sizing, key management (KMS/HSM) or validator setup. This is the CLI's single-host demo stack on a CI runner.
- The Private Network route (Private Network Hub, encrypted messages, Enygma). The stack runs without a hub.
- Whether any DeFi application accepts the mirror token, or whether liquidity exists for it.
- Bridge failure handling beyond the cases above. Failure paths are described from the Rayls docs, not tested here.
- Anything on Rayls mainnet.

## How results are reported

- Numbers are copied from `results.env` of each run, with the run id and blocks.
- Delivery times are "observed in this run on this runner", not guarantees.
- "Not found" in T7 means not found by the public RPC for the scanned hashes. It does not cover other metadata (for example the public relayer's own transactions, which are public by design).
