# Provenance

Luxury Goods Authentication Network — every item carries a verifiable origin story, from haute couture to limited drops.

Provenance is a Stacks smart contract that brings on-chain provenance tracking to physical luxury goods. Brands register items with serial numbers, independent certifiers attest to authenticity, and ownership transfers through a two-step escrow-backed system. Every action — from first mint to final sale — is appended to an immutable provenance log.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Architecture](#architecture)
  - [Roles](#roles)
  - [Item Lifecycle](#item-lifecycle)
  - [Escrow Lifecycle](#escrow-lifecycle)
- [Contract Reference](#contract-reference)
  - [Constants and Status Codes](#constants-and-status-codes)
  - [Error Codes](#error-codes)
  - [Brand Management](#brand-management)
  - [Certifier Management](#certifier-management)
  - [Item Registration](#item-registration)
  - [Verification](#verification)
  - [Status Management](#status-management)
  - [Ownership Transfer](#ownership-transfer)
  - [Escrow](#escrow)
  - [Protocol Administration](#protocol-administration)
  - [Read-Only Functions](#read-only-functions)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [Protocol Fee](#protocol-fee)
- [Security Considerations](#security-considerations)

---

## Overview

Provenance solves the counterfeiting problem for luxury goods by anchoring each item's identity and history to the Stacks blockchain. A luxury house registers items by serial number, a trusted certifier verifies them, and buyers can purchase with STX through an escrow that atomically transfers both funds and ownership. The result is an unforgeable chain of custody that any wallet or front-end can query.

---

## Features

- **Brand registry** — luxury houses register once and become the sole admin for their catalog
- **Serial-number uniqueness** — the contract enforces one item record per serial number per brand
- **Independent certifier network** — the contract owner appoints trusted authenticators; their verification count is tracked on-chain
- **Immutable provenance log** — every mint, verification, transfer, flag, and status change is appended to a per-item log and cannot be altered
- **Two-step ownership transfer** — sellers offer, buyers accept; no unilateral transfers possible
- **Trustless STX escrow** — buyers lock funds on-chain; sellers release to trigger simultaneous payment and ownership transfer; buyers can reclaim after expiry
- **Protocol fee** — configurable basis-point fee collected on escrow settlements, capped at 10%
- **Item status machine** — items progress through minted, verified, flagged, stolen, and destroyed states with enforced transitions
- **Limited-edition support** — optional edition number and edition size fields for numbered drops

---

## Architecture

### Roles

| Role | Description |
|---|---|
| Contract Owner | Deploys the contract; registers and deactivates certifiers; resolves disputes; updates fee and treasury |
| Brand Admin | Registers the brand; registers items; updates metadata URIs; marks items destroyed; can flag items |
| Certifier | Contract-owner-appointed authenticator; calls `verify-item` to attest to authenticity |
| Item Owner | Holds a verified item; can offer transfers, report theft, flag items, and open escrows as buyer |
| Buyer | Opens an escrow against a verified item; accepts transfer via `accept-transfer` or retrieves funds after expiry |

### Item Lifecycle

```
register-item
     |
     v
  MINTED (u0)
     |
     | verify-item (certifier)
     v
  VERIFIED (u1) <-----+
     |                |
     | flag-item       | clear-flag (contract owner)
     v                |
  FLAGGED (u2) -------+
     |
     | (any non-destroyed state)
     | report-stolen
     v
  STOLEN (u3)
     |
     | destroy-item (brand admin)
     v
  DESTROYED (u4)
```

Only items in `VERIFIED` status can be transferred or used in escrow purchases.

### Escrow Lifecycle

```
open-escrow (buyer locks STX)
     |
     v
  PENDING (u0)
     |
     +-- release-escrow (seller, within expiry) --> RELEASED (u1)
     |     - payout to seller (amount minus fee)
     |     - fee to treasury
     |     - item ownership transferred to buyer
     |
     +-- refund-escrow (buyer, after expiry)    --> REFUNDED (u2)
     |     - full amount returned to buyer
     |
     +-- cancel-escrow (contract owner)         --> REFUNDED (u2)
           - full amount returned to buyer
```

Escrows expire after approximately 10 days (1440 blocks at one block per 10 minutes).

---

## Contract Reference

### Constants and Status Codes

| Constant | Value | Meaning |
|---|---|---|
| `STATUS-MINTED` | `u0` | Item registered, not yet verified |
| `STATUS-VERIFIED` | `u1` | Authenticity confirmed by a certifier |
| `STATUS-FLAGGED` | `u2` | Under review or dispute |
| `STATUS-STOLEN` | `u3` | Reported stolen by owner |
| `STATUS-DESTROYED` | `u4` | Physically destroyed or permanently delisted |
| `ESCROW-PENDING` | `u0` | Escrow open, awaiting seller action |
| `ESCROW-RELEASED` | `u1` | Escrow settled; ownership transferred |
| `ESCROW-REFUNDED` | `u2` | Escrow refunded to buyer |
| `ESCROW-EXPIRY-BLOCKS` | `u1440` | ~10 days in blocks |

### Error Codes

| Constant | Code | Trigger |
|---|---|---|
| `ERR-NOT-AUTHORIZED` | `u100` | Caller lacks permission for the operation |
| `ERR-BRAND-NOT-FOUND` | `u101` | No brand exists with the given ID |
| `ERR-BRAND-EXISTS` | `u102` | Brand or admin principal is already registered |
| `ERR-ITEM-NOT-FOUND` | `u103` | No item exists with the given ID |
| `ERR-ITEM-EXISTS` | `u104` | Serial number already registered for this brand |
| `ERR-CERTIFIER-NOT-FOUND` | `u105` | No certifier exists with the given ID or principal |
| `ERR-CERTIFIER-EXISTS` | `u106` | Principal is already registered as a certifier |
| `ERR-NOT-ITEM-OWNER` | `u107` | Caller does not own the item |
| `ERR-ITEM-STOLEN` | `u108` | Operation disallowed on a stolen item |
| `ERR-ALREADY-VERIFIED` | `u109` | Item is not in minted status; cannot re-verify |
| `ERR-NOT-BRAND-ADMIN` | `u110` | Caller is not the admin of the relevant brand |
| `ERR-INVALID-STATUS` | `u111` | Item or escrow status does not permit the operation |
| `ERR-TRANSFER-PENDING` | `u112` | An unresolved transfer offer already exists for this item |
| `ERR-NO-PENDING-TRANSFER` | `u113` | No pending transfer offer exists for this item |
| `ERR-INVALID-RECIPIENT` | `u114` | Recipient is the caller, or other invalid recipient condition |
| `ERR-BRAND-SUSPENDED` | `u115` | Brand has been deactivated by the contract owner |
| `ERR-CERTIFIER-INACTIVE` | `u116` | Certifier has been deactivated |
| `ERR-ITEM-NOT-VERIFIED` | `u117` | Item must be in verified status for this operation |
| `ERR-INVALID-STRING` | `u118` | Reserved for future string validation |
| `ERR-ESCROW-NOT-FOUND` | `u119` | No escrow exists with the given ID |
| `ERR-ESCROW-EXISTS` | `u120` | An active escrow already exists for this item |
| `ERR-INSUFFICIENT-FUNDS` | `u121` | Escrow amount must be greater than zero |
| `ERR-ESCROW-EXPIRED` | `u122` | Escrow has passed its expiry block; seller can no longer release |
| `ERR-ESCROW-NOT-EXPIRED` | `u123` | Escrow has not yet expired; buyer cannot yet claim refund |

---

### Brand Management

#### `register-brand`

```clarity
(register-brand (name (string-ascii 64)) (website (string-ascii 256)))
```

Registers the calling principal as a brand admin and creates a new brand record. Each principal can administer at most one brand.

| Parameter | Type | Description |
|---|---|---|
| `name` | `string-ascii 64` | Human-readable brand name |
| `website` | `string-ascii 256` | Brand website URL |

Returns `(ok uint)` where the uint is the new brand ID.

---

#### `transfer-brand-admin`

```clarity
(transfer-brand-admin (brand-id uint) (new-admin principal))
```

Transfers brand administration to a new principal. The new admin must not already administer another brand. Callable only by the current brand admin.

| Parameter | Type | Description |
|---|---|---|
| `brand-id` | `uint` | ID of the brand to transfer |
| `new-admin` | `principal` | Stacks address of the incoming admin |

Returns `(ok true)`.

---

#### `set-brand-active`

```clarity
(set-brand-active (brand-id uint) (active bool))
```

Activates or suspends a brand. Suspended brands cannot register new items. Callable only by the contract owner.

| Parameter | Type | Description |
|---|---|---|
| `brand-id` | `uint` | ID of the brand |
| `active` | `bool` | `true` to activate, `false` to suspend |

Returns `(ok true)`.

---

### Certifier Management

#### `register-certifier`

```clarity
(register-certifier (name (string-ascii 64)) (certifier principal))
```

Registers a trusted third-party authenticator. Callable only by the contract owner.

| Parameter | Type | Description |
|---|---|---|
| `name` | `string-ascii 64` | Certifier name or organization |
| `certifier` | `principal` | Stacks address that will call `verify-item` |

Returns `(ok uint)` where the uint is the new certifier ID.

---

#### `set-certifier-active`

```clarity
(set-certifier-active (certifier-id uint) (active bool))
```

Activates or deactivates a certifier. Inactive certifiers cannot verify items. Callable only by the contract owner.

| Parameter | Type | Description |
|---|---|---|
| `certifier-id` | `uint` | ID of the certifier |
| `active` | `bool` | `true` to activate, `false` to deactivate |

Returns `(ok true)`.

---

### Item Registration

#### `register-item`

```clarity
(register-item
  (name          (string-ascii 64))
  (description   (string-ascii 256))
  (category      (string-ascii 64))
  (serial-number (string-ascii 64))
  (metadata-uri  (string-ascii 256))
  (edition       (optional uint))
  (edition-size  (optional uint)))
```

Registers a new item on-chain under the calling principal's brand. The serial number must be unique within the brand. The calling principal becomes the initial owner. Appends a `"minted"` provenance entry.

| Parameter | Type | Description |
|---|---|---|
| `name` | `string-ascii 64` | Item name, e.g. "Birkin 30 Togo Gold" |
| `description` | `string-ascii 256` | Detailed item description |
| `category` | `string-ascii 64` | Item category, e.g. "handbag", "watch", "sneaker" |
| `serial-number` | `string-ascii 64` | Manufacturer serial number; must be unique per brand |
| `metadata-uri` | `string-ascii 256` | URI to off-chain metadata (IPFS, Arweave, etc.) |
| `edition` | `(optional uint)` | Edition number for limited drops, e.g. `(some u42)` |
| `edition-size` | `(optional uint)` | Total edition size, e.g. `(some u500)` |

Returns `(ok uint)` where the uint is the new item ID.

---

#### `update-metadata-uri`

```clarity
(update-metadata-uri (item-id uint) (metadata-uri (string-ascii 256)))
```

Updates the off-chain metadata URI for an item. Only callable by the brand admin of the item's brand. Item must be in `MINTED` or `VERIFIED` status.

| Parameter | Type | Description |
|---|---|---|
| `item-id` | `uint` | ID of the item to update |
| `metadata-uri` | `string-ascii 256` | New metadata URI |

Returns `(ok true)`.

---

### Verification

#### `verify-item`

```clarity
(verify-item (item-id uint) (note (string-ascii 128)))
```

Certifies an item's authenticity. Callable only by a registered, active certifier. The item must be in `MINTED` status. Sets status to `VERIFIED`, records the certifier ID and block height, increments the certifier's verification counter, and appends a `"verified"` provenance entry.

| Parameter | Type | Description |
|---|---|---|
| `item-id` | `uint` | ID of the item to verify |
| `note` | `string-ascii 128` | Free-text note from the certifier, stored in the provenance log |

Returns `(ok true)`.

---

### Status Management

#### `report-stolen`

```clarity
(report-stolen (item-id uint) (note (string-ascii 128)))
```

Marks an item as stolen. Callable only by the current item owner. Item must not be in `DESTROYED` status. Appends a `"stolen"` provenance entry.

| Parameter | Type | Description |
|---|---|---|
| `item-id` | `uint` | ID of the item |
| `note` | `string-ascii 128` | Context or incident reference |

Returns `(ok true)`.

---

#### `flag-item`

```clarity
(flag-item (item-id uint) (note (string-ascii 128)))
```

Places an item under review. Callable by the item owner or the brand admin of the item's brand. Item must not be in `DESTROYED` status. Appends a `"flagged"` provenance entry.

| Parameter | Type | Description |
|---|---|---|
| `item-id` | `uint` | ID of the item |
| `note` | `string-ascii 128` | Reason for flagging |

Returns `(ok true)`.

---

#### `clear-flag`

```clarity
(clear-flag (item-id uint) (note (string-ascii 128)))
```

Resolves a dispute and restores the item to its pre-flag status. If a certifier ID is present on the item the status returns to `VERIFIED`; otherwise it returns to `MINTED`. Callable only by the contract owner. Item must be in `FLAGGED` status. Appends a `"flag-cleared"` provenance entry.

| Parameter | Type | Description |
|---|---|---|
| `item-id` | `uint` | ID of the item |
| `note` | `string-ascii 128` | Resolution note |

Returns `(ok true)`.

---

#### `destroy-item`

```clarity
(destroy-item (item-id uint) (note (string-ascii 128)))
```

Permanently marks an item as destroyed. Callable only by the brand admin of the item's brand. Item must not already be in `DESTROYED` status. Appends a `"destroyed"` provenance entry.

| Parameter | Type | Description |
|---|---|---|
| `item-id` | `uint` | ID of the item |
| `note` | `string-ascii 128` | Reason for destruction or delisting |

Returns `(ok true)`.

---

### Ownership Transfer

Transfer uses a two-step offer-accept model. Only items in `VERIFIED` status can be transferred.

#### `offer-transfer`

```clarity
(offer-transfer (item-id uint) (recipient principal))
```

Step 1. The current owner proposes a transfer to a specific recipient. Only one pending offer per item is allowed at a time. The recipient cannot be the sender.

| Parameter | Type | Description |
|---|---|---|
| `item-id` | `uint` | ID of the item to transfer |
| `recipient` | `principal` | Intended new owner |

Returns `(ok true)`.

---

#### `accept-transfer`

```clarity
(accept-transfer (item-id uint))
```

Step 2. The designated recipient accepts the pending transfer offer. Updates item ownership and appends a `"transferred"` provenance entry. Callable only by the principal named in the offer.

| Parameter | Type | Description |
|---|---|---|
| `item-id` | `uint` | ID of the item |

Returns `(ok true)`.

---

#### `cancel-transfer`

```clarity
(cancel-transfer (item-id uint))
```

The original sender withdraws their pending transfer offer. Appends a `"transfer-cancelled"` provenance entry. Callable only by the principal who created the offer.

| Parameter | Type | Description |
|---|---|---|
| `item-id` | `uint` | ID of the item |

Returns `(ok true)`.

---

### Escrow

Escrow enables trustless STX purchases. The buyer locks funds; the seller confirms delivery and triggers atomic settlement. A protocol fee is deducted from the payout. One active escrow per item is permitted at a time.

#### `open-escrow`

```clarity
(open-escrow (item-id uint) (amount uint))
```

Buyer opens an escrow by locking STX in the contract. Item must be `VERIFIED`. Buyer cannot be the current owner. Escrow expires after approximately 1440 blocks (~10 days).

| Parameter | Type | Description |
|---|---|---|
| `item-id` | `uint` | ID of the item being purchased |
| `amount` | `uint` | STX amount in micro-STX (must be greater than zero) |

Returns `(ok uint)` where the uint is the new escrow ID.

---

#### `release-escrow`

```clarity
(release-escrow (escrow-id uint))
```

Seller confirms delivery. Must be called before the escrow expires. Transfers `amount - fee` to the seller, `fee` to the treasury, and item ownership to the buyer. Sets escrow state to `RELEASED`. Appends a `"transferred"` provenance entry.

| Parameter | Type | Description |
|---|---|---|
| `escrow-id` | `uint` | ID of the escrow to release |

Returns `(ok true)`.

---

#### `refund-escrow`

```clarity
(refund-escrow (escrow-id uint))
```

Buyer reclaims their locked STX after the escrow has expired without seller action. Callable only by the buyer, only after expiry. Sets escrow state to `REFUNDED`.

| Parameter | Type | Description |
|---|---|---|
| `escrow-id` | `uint` | ID of the expired escrow |

Returns `(ok true)`.

---

#### `cancel-escrow`

```clarity
(cancel-escrow (escrow-id uint) (note (string-ascii 128)))
```

Contract owner cancels an active escrow for dispute resolution and refunds the full amount to the buyer. Sets escrow state to `REFUNDED`. Appends an `"escrow-cancelled"` provenance entry.

| Parameter | Type | Description |
|---|---|---|
| `escrow-id` | `uint` | ID of the escrow to cancel |
| `note` | `string-ascii 128` | Reason for cancellation |

Returns `(ok true)`.

---

### Protocol Administration

#### `set-protocol-fee-bps`

```clarity
(set-protocol-fee-bps (bps uint))
```

Updates the protocol fee in basis points. Maximum allowed value is `u1000` (10%). Default is `u250` (2.5%). Callable only by the contract owner.

| Parameter | Type | Description |
|---|---|---|
| `bps` | `uint` | New fee in basis points (1 bps = 0.01%) |

Returns `(ok true)`.

---

#### `set-treasury`

```clarity
(set-treasury (new-treasury principal))
```

Updates the treasury address that receives protocol fees from escrow settlements. Callable only by the contract owner.

| Parameter | Type | Description |
|---|---|---|
| `new-treasury` | `principal` | Stacks address of the new treasury |

Returns `(ok true)`.

---

### Read-Only Functions

| Function | Parameters | Returns | Description |
|---|---|---|---|
| `get-item` | `item-id: uint` | `(optional item)` | Full item record by ID |
| `get-brand` | `brand-id: uint` | `(optional brand)` | Full brand record by ID |
| `get-brand-for-admin` | `admin: principal` | `(optional brand)` | Brand record for a given admin principal |
| `get-certifier` | `certifier-id: uint` | `(optional certifier)` | Full certifier record by ID |
| `get-certifier-for-principal` | `who: principal` | `(optional certifier)` | Certifier record for a given principal |
| `get-escrow` | `escrow-id: uint` | `(optional escrow)` | Full escrow record by ID |
| `get-item-escrow` | `item-id: uint` | `(optional escrow)` | Active escrow for a given item |
| `get-pending-transfer` | `item-id: uint` | `(optional transfer)` | Pending transfer offer for a given item |
| `get-provenance-entry` | `item-id: uint, entry-index: uint` | `(optional entry)` | Single provenance log entry by item and index |
| `get-provenance-count` | `item-id: uint` | `uint` | Number of provenance log entries for an item |
| `lookup-item-by-serial` | `brand-id: uint, serial-number: string-ascii 64` | `(optional item)` | Item record by brand ID and manufacturer serial number |
| `get-item-status` | `item-id: uint` | `(optional uint)` | Item status code |
| `is-item-authentic` | `item-id: uint` | `bool` | Returns `true` only if item status is `VERIFIED` |
| `get-next-item-id` | — | `uint` | Next item ID counter value |
| `get-next-brand-id` | — | `uint` | Next brand ID counter value |
| `get-next-certifier-id` | — | `uint` | Next certifier ID counter value |
| `get-protocol-fee-bps` | — | `uint` | Current protocol fee in basis points |
| `get-treasury` | — | `principal` | Current treasury address |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2 or later
- [Node.js](https://nodejs.org/) v18 or later (for the test suite)
- A Stacks wallet and STX for mainnet or testnet deployment

### Clone and Initialize

```bash
git clone https://github.com/your-org/provenance.git
cd provenance
clarinet check
```

`clarinet check` parses and type-checks the contract. Resolve any reported errors before proceeding.

### Project Structure

```
provenance/
  contracts/
    provenance.clar       # Main contract
  tests/
    provenance.test.ts    # Clarinet test suite
  Clarinet.toml           # Project manifest
  settings/
    Devnet.toml
    Testnet.toml
    Mainnet.toml
```

---

## Running Tests

```bash
clarinet test
```

To run with coverage reporting:

```bash
clarinet test --coverage
```

To launch the Clarinet console for interactive exploration:

```bash
clarinet console
```

Example console session:

```clarity
;; Register a brand
(contract-call? .provenance register-brand "Maison Example" "https://example.com")

;; Register an item (as brand admin)
(contract-call? .provenance register-item
  "Classic Tote"
  "Full-grain leather tote, FW2025 collection"
  "handbag"
  "SN-2025-00001"
  "ipfs://Qm..."
  none
  none)

;; Query item
(contract-call? .provenance get-item u1)
```

---

## Deployment

### Testnet

1. Add your testnet deployer mnemonic to `settings/Testnet.toml`.

2. Fund the deployer address with testnet STX from the [Stacks testnet faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

3. Deploy:

```bash
clarinet deployments apply --devnet
```

For testnet:

```bash
clarinet deployments generate --testnet
clarinet deployments apply --testnet
```

4. After deployment, call `register-certifier` from the deployer address to add at least one trusted certifier before items can be verified.

### Mainnet

1. Populate `settings/Mainnet.toml` with the deployer credentials.

2. Generate the deployment plan:

```bash
clarinet deployments generate --mainnet
```

3. Review the generated plan in `deployments/` and confirm all contract addresses.

4. Apply:

```bash
clarinet deployments apply --mainnet
```

5. Record the deployed contract principal, then perform the following initialization transactions in order:

   - Call `set-treasury` with the protocol fee collection address.
   - Call `set-protocol-fee-bps` if the default 2.5% requires adjustment.
   - Call `register-certifier` for each authorized authenticator.
   - Onboard brands by having each brand admin call `register-brand`.

---

## Protocol Fee

The protocol fee is charged on escrow settlements only, not on direct transfers.

| Variable | Default | Maximum |
|---|---|---|
| Fee rate | 250 bps (2.5%) | 1000 bps (10%) |

Fee calculation:

```
fee = floor(amount * protocol-fee-bps / 10000)
seller payout = amount - fee
```

The fee is transferred to the `treasury` principal at the time `release-escrow` is called. If the computed fee rounds to zero (for very small amounts), no fee transfer is executed.

---

## Security Considerations

**Serial number uniqueness** is enforced at the brand level via the `serial-index` map. Two different brands can legitimately share a serial number format; uniqueness is scoped to each brand ID.

**Two-step transfers** prevent front-running and accidental transfers. An owner cannot transfer to themselves, and only the named recipient can accept.

**Escrow funds** are held by the contract principal (`as-contract tx-sender`). Sellers release escrow voluntarily; buyers can only reclaim after expiry. The contract owner can cancel for dispute resolution but cannot redirect funds to an arbitrary address — refunds always go to the buyer.

**Item status gating** on transfers and escrow ensures that buyers can only purchase items whose authenticity has been attested to by a registered certifier. Flagged, stolen, and destroyed items are blocked from commerce.

**Provenance log integrity** is append-only by design. Entries are indexed by a monotonically increasing counter and the underlying map is never deleted, providing a tamper-evident audit trail.

**Protocol fee cap** prevents the contract owner from setting a fee that would render the system unusable. Any attempt to set `bps > 1000` fails with `ERR-INVALID-STATUS`.