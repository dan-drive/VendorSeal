# VendorSeal

A Clarity smart contract deployed on the Stacks blockchain that manages the full lifecycle of service-provider engagement: vendor registration, competitive bid governance, performance scoring, and immutable audit trails.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Architecture](#architecture)
  - [Data Structures](#data-structures)
  - [Status Enumerations](#status-enumerations)
  - [Error Codes](#error-codes)
- [Contract Functions](#contract-functions)
  - [Vendor Management](#vendor-management)
  - [Project Management](#project-management)
  - [Bid Submission](#bid-submission)
  - [Performance Scoring](#performance-scoring)
  - [Admin and Governance](#admin-and-governance)
  - [Read-Only Functions](#read-only-functions)
- [Project Lifecycle](#project-lifecycle)
- [Installation](#installation)
- [Testing](#testing)
- [Deployment](#deployment)
- [Security Considerations](#security-considerations)
- [License](#license)

---

## Overview

VendorSeal provides a trustless, on-chain procurement system. Organizations can publish projects, collect competitive bids from registered vendors within a defined block window, award contracts, track active work, and gather verifiable performance scores once work is complete. Every state transition is recorded in an append-only audit log stored directly on-chain.

---

## Features

- **Vendor Registry** — Principals register once as vendors with a name and service category. Profiles can be updated by the owner and moderated by the contract owner.
- **Competitive Bidding** — Projects open a time-bounded bid window (measured in Stacks block heights). Active vendors may submit one bid per project and revise it while the window remains open.
- **Project Lifecycle Governance** — Projects move through seven well-defined statuses (Draft, Open, Evaluating, Awarded, Active, Complete, Cancelled). Only authorized principals may trigger each transition.
- **Contract Award** — The project creator selects a winning bid during the evaluation phase. The selected vendor's win counter is automatically incremented.
- **Performance Scoring** — After a project is marked complete, any principal except the vendor owner may submit a score (1–100) with a comment. One score per scorer per project is enforced. Aggregate scores are tracked on the vendor record.
- **Immutable Audit Trail** — Every write operation records an entry in an on-chain audit log capturing the actor, action type, entity type and ID, descriptive detail, and block height.
- **Admin Escape Hatch** — The contract owner can override project status in exceptional governance situations.
- **Status Label Helpers** — Read-only helpers translate numeric status codes to human-readable strings.

---

## Architecture

### Data Structures

| Map | Key | Purpose |
|---|---|---|
| `vendors` | `vendor-id` | Stores vendor profile, status, aggregate score, and win count |
| `principal-to-vendor` | `owner` | Reverse lookup from principal to vendor ID |
| `projects` | `project-id` | Stores project metadata, budget, bid window heights, and status |
| `project-creators` | `project-id` | Authorization record for project creator checks |
| `bids` | `bid-id` | Stores bid amount, proposal, delivery estimate, and status |
| `project-vendor-bid` | `project-id, vendor-id` | Prevents duplicate bids and enables bid lookup by vendor |
| `performance-scores` | `score-id` | Stores scorer, score value, comment, and block height |
| `project-scorer` | `project-id, scorer` | Prevents duplicate scores per scorer per project |
| `audit-log` | `audit-id` | Append-only record of every state-changing action |

### Status Enumerations

**Vendor Status**

| Constant | Value | Meaning |
|---|---|---|
| `VENDOR-STATUS-ACTIVE` | `1` | Vendor may submit bids |
| `VENDOR-STATUS-INACTIVE` | `2` | Vendor cannot participate in bids |
| `VENDOR-STATUS-SUSPENDED` | `3` | Vendor is suspended by contract owner |

**Project Status**

| Constant | Value | Meaning |
|---|---|---|
| `PROJECT-STATUS-DRAFT` | `1` | Created but bidding not yet open |
| `PROJECT-STATUS-OPEN` | `2` | Accepting bids within the block window |
| `PROJECT-STATUS-EVALUATING` | `3` | Bid window closed, bids under review |
| `PROJECT-STATUS-AWARDED` | `4` | Winning bid selected, vendor notified |
| `PROJECT-STATUS-ACTIVE` | `5` | Work is in progress |
| `PROJECT-STATUS-COMPLETE` | `6` | Work finished; performance scoring enabled |
| `PROJECT-STATUS-CANCELLED` | `7` | Project cancelled by creator |

**Bid Status**

| Value | Meaning |
|---|---|
| `1` | Pending |
| `2` | Accepted (winning bid) |
| `3` | Rejected |

### Error Codes

| Constant | Code | Trigger Condition |
|---|---|---|
| `ERR-NOT-OWNER` | `u100` | Caller is not the contract owner |
| `ERR-NOT-AUTHORIZED` | `u101` | Caller lacks permission for this action |
| `ERR-VENDOR-EXISTS` | `u102` | Principal is already registered as a vendor |
| `ERR-VENDOR-NOT-FOUND` | `u103` | No vendor record found for the given ID or principal |
| `ERR-BID-NOT-FOUND` | `u104` | No bid record found for the given ID |
| `ERR-PROJECT-NOT-FOUND` | `u105` | No project record found for the given ID |
| `ERR-PROJECT-EXISTS` | `u106` | Project already exists (reserved) |
| `ERR-INVALID-SCORE` | `u107` | Score is outside the 1–100 range |
| `ERR-INVALID-STATUS` | `u108` | Target status is invalid for this transition |
| `ERR-BID-WINDOW-CLOSED` | `u109` | Bid window has passed or project is not open |
| `ERR-BID-WINDOW-OPEN` | `u110` | Action requires the bid window to be closed |
| `ERR-ALREADY-BID` | `u111` | Vendor has already submitted a bid on this project |
| `ERR-ALREADY-SCORED` | `u112` | Caller has already scored this project |
| `ERR-VENDOR-INACTIVE` | `u113` | Vendor is not in active status |
| `ERR-INVALID-AMOUNT` | `u114` | Amount is zero or otherwise invalid |
| `ERR-SELF-SCORE` | `u115` | Vendor owner cannot score their own project |
| `ERR-NOT-SELECTED-VENDOR` | `u116` | Project has no selected vendor |
| `ERR-PROJECT-NOT-COMPLETE` | `u117` | Project must be in complete status to score |
| `ERR-INVALID-PARAM` | `u118` | A required parameter is empty or invalid |

---

## Contract Functions

### Vendor Management

---

#### `register-vendor`

```
(register-vendor (name (string-ascii 80)) (category (string-ascii 40)))
```

Registers the calling principal as a new vendor. Each principal may only register once.

| Parameter | Type | Description |
|---|---|---|
| `name` | `string-ascii 80` | Display name of the vendor (must be non-empty) |
| `category` | `string-ascii 40` | Service category (must be non-empty) |

**Returns:** `(ok uint)` — the new vendor ID.

**Errors:** `ERR-INVALID-PARAM`, `ERR-VENDOR-EXISTS`

---

#### `update-vendor-profile`

```
(update-vendor-profile (name (string-ascii 80)) (category (string-ascii 40)))
```

Allows a registered vendor to update their own name and category. The caller must already be registered as a vendor.

| Parameter | Type | Description |
|---|---|---|
| `name` | `string-ascii 80` | Updated display name (must be non-empty) |
| `category` | `string-ascii 40` | Updated service category |

**Returns:** `(ok uint)` — the vendor ID.

**Errors:** `ERR-VENDOR-NOT-FOUND`, `ERR-INVALID-PARAM`

---

#### `set-vendor-status`

```
(set-vendor-status (vendor-id uint) (new-status uint))
```

Contract owner sets a vendor's status to active (`1`), inactive (`2`), or suspended (`3`). Only callable by the contract owner.

| Parameter | Type | Description |
|---|---|---|
| `vendor-id` | `uint` | Target vendor's ID |
| `new-status` | `uint` | New status value (1, 2, or 3) |

**Returns:** `(ok true)`

**Errors:** `ERR-NOT-OWNER`, `ERR-VENDOR-NOT-FOUND`, `ERR-INVALID-STATUS`

---

### Project Management

---

#### `create-project`

```
(create-project (title (string-ascii 120)) (description (string-ascii 300)) (budget-ustx uint))
```

Creates a new project in Draft status. Any principal may create a project.

| Parameter | Type | Description |
|---|---|---|
| `title` | `string-ascii 120` | Project title (must be non-empty) |
| `description` | `string-ascii 300` | Detailed description of requirements |
| `budget-ustx` | `uint` | Maximum budget in micro-STX (must be greater than zero) |

**Returns:** `(ok uint)` — the new project ID.

**Errors:** `ERR-INVALID-PARAM`, `ERR-INVALID-AMOUNT`

---

#### `open-bidding`

```
(open-bidding (project-id uint) (open-for-blocks uint))
```

Transitions a Draft project to Open status, starting the bid window. Only the project creator may call this. The bid window closes at `current-block-height + open-for-blocks`.

| Parameter | Type | Description |
|---|---|---|
| `project-id` | `uint` | Target project ID |
| `open-for-blocks` | `uint` | Duration of the bid window in Stacks blocks (must be greater than zero) |

**Returns:** `(ok true)`

**Errors:** `ERR-PROJECT-NOT-FOUND`, `ERR-NOT-AUTHORIZED`, `ERR-INVALID-STATUS`, `ERR-INVALID-PARAM`

---

#### `close-bidding`

```
(close-bidding (project-id uint))
```

Transitions an Open project to Evaluating status. Callable by any principal once the bid window block height has passed. This prevents creator monopoly over the transition.

| Parameter | Type | Description |
|---|---|---|
| `project-id` | `uint` | Target project ID |

**Returns:** `(ok true)`

**Errors:** `ERR-PROJECT-NOT-FOUND`, `ERR-INVALID-STATUS`, `ERR-BID-WINDOW-OPEN`

---

#### `award-project`

```
(award-project (project-id uint) (bid-id uint))
```

Project creator selects a winning bid, transitioning the project to Awarded status. The winning bid is marked accepted and the vendor's `projects-won` counter is incremented.

| Parameter | Type | Description |
|---|---|---|
| `project-id` | `uint` | Target project ID (must be in Evaluating status) |
| `bid-id` | `uint` | ID of the winning bid (must belong to this project) |

**Returns:** `(ok true)`

**Errors:** `ERR-PROJECT-NOT-FOUND`, `ERR-BID-NOT-FOUND`, `ERR-NOT-AUTHORIZED`, `ERR-INVALID-STATUS`, `ERR-INVALID-PARAM`, `ERR-VENDOR-NOT-FOUND`, `ERR-VENDOR-INACTIVE`

---

#### `start-project`

```
(start-project (project-id uint))
```

Confirms work has begun, transitioning the project from Awarded to Active. Either the project creator or the selected vendor may call this function.

| Parameter | Type | Description |
|---|---|---|
| `project-id` | `uint` | Target project ID (must be in Awarded status) |

**Returns:** `(ok true)`

**Errors:** `ERR-PROJECT-NOT-FOUND`, `ERR-INVALID-STATUS`, `ERR-NOT-AUTHORIZED`

---

#### `complete-project`

```
(complete-project (project-id uint))
```

Project creator marks work as finished, transitioning the project from Active to Complete. Once complete, performance scoring is enabled for this project.

| Parameter | Type | Description |
|---|---|---|
| `project-id` | `uint` | Target project ID (must be in Active status) |

**Returns:** `(ok true)`

**Errors:** `ERR-PROJECT-NOT-FOUND`, `ERR-NOT-AUTHORIZED`, `ERR-INVALID-STATUS`

---

#### `cancel-project`

```
(cancel-project (project-id uint))
```

Project creator cancels a project that is still in Draft or Open status. Projects in later stages cannot be cancelled through this function.

| Parameter | Type | Description |
|---|---|---|
| `project-id` | `uint` | Target project ID (must be in Draft or Open status) |

**Returns:** `(ok true)`

**Errors:** `ERR-PROJECT-NOT-FOUND`, `ERR-NOT-AUTHORIZED`, `ERR-INVALID-STATUS`

---

### Bid Submission

---

#### `submit-bid`

```
(submit-bid (project-id uint) (amount-ustx uint) (proposal (string-ascii 300)) (delivery-blocks uint))
```

Registered, active vendor submits a competitive bid on an open project. Each vendor may submit at most one bid per project.

| Parameter | Type | Description |
|---|---|---|
| `project-id` | `uint` | Target project ID (must be in Open status and within the block window) |
| `amount-ustx` | `uint` | Proposed bid amount in micro-STX (must be greater than zero) |
| `proposal` | `string-ascii 300` | Written proposal describing approach and qualifications |
| `delivery-blocks` | `uint` | Estimated delivery time in Stacks blocks (must be greater than zero) |

**Returns:** `(ok uint)` — the new bid ID.

**Errors:** `ERR-VENDOR-NOT-FOUND`, `ERR-VENDOR-INACTIVE`, `ERR-PROJECT-NOT-FOUND`, `ERR-BID-WINDOW-CLOSED`, `ERR-INVALID-AMOUNT`, `ERR-INVALID-PARAM`, `ERR-ALREADY-BID`

---

#### `update-bid`

```
(update-bid (bid-id uint) (amount-ustx uint) (proposal (string-ascii 300)) (delivery-blocks uint))
```

Vendor revises an existing bid while the project's bid window is still open. Only the vendor who submitted the original bid may update it.

| Parameter | Type | Description |
|---|---|---|
| `bid-id` | `uint` | ID of the bid to update |
| `amount-ustx` | `uint` | Revised bid amount in micro-STX (must be greater than zero) |
| `proposal` | `string-ascii 300` | Revised proposal text |
| `delivery-blocks` | `uint` | Revised delivery estimate in Stacks blocks |

**Returns:** `(ok true)`

**Errors:** `ERR-BID-NOT-FOUND`, `ERR-VENDOR-NOT-FOUND`, `ERR-NOT-AUTHORIZED`, `ERR-BID-WINDOW-CLOSED`, `ERR-INVALID-AMOUNT`, `ERR-INVALID-PARAM`

---

### Performance Scoring

---

#### `score-vendor`

```
(score-vendor (project-id uint) (score uint) (comment (string-ascii 200)))
```

Submits a performance score for the selected vendor of a completed project. Any principal except the vendor's own owner may submit exactly one score per project. The score is added to the vendor's cumulative total.

| Parameter | Type | Description |
|---|---|---|
| `project-id` | `uint` | ID of the completed project |
| `score` | `uint` | Performance score from 1 to 100 (inclusive) |
| `comment` | `string-ascii 200` | Narrative justification for the score |

**Returns:** `(ok uint)` — the new score ID.

**Errors:** `ERR-PROJECT-NOT-FOUND`, `ERR-NOT-SELECTED-VENDOR`, `ERR-VENDOR-NOT-FOUND`, `ERR-PROJECT-NOT-COMPLETE`, `ERR-INVALID-SCORE`, `ERR-ALREADY-SCORED`, `ERR-SELF-SCORE`

---

### Admin and Governance

---

#### `admin-set-project-status`

```
(admin-set-project-status (project-id uint) (new-status uint))
```

Governance escape hatch allowing the contract owner to override a project's status to any valid value (1–7). Use only in exceptional circumstances. All overrides are recorded in the audit log.

| Parameter | Type | Description |
|---|---|---|
| `project-id` | `uint` | Target project ID |
| `new-status` | `uint` | New status value (1 through 7) |

**Returns:** `(ok true)`

**Errors:** `ERR-NOT-OWNER`, `ERR-PROJECT-NOT-FOUND`, `ERR-INVALID-STATUS`

---

### Read-Only Functions

| Function | Parameters | Returns | Description |
|---|---|---|---|
| `get-vendor` | `vendor-id uint` | `(optional vendor)` | Full vendor record by ID |
| `get-vendor-by-principal` | `addr principal` | `(optional vendor)` | Full vendor record by principal address |
| `get-vendor-average-score` | `vendor-id uint` | `(optional uint)` | Integer average score; returns `0` if unscored |
| `get-project` | `project-id uint` | `(optional project)` | Full project record by ID |
| `get-bid` | `bid-id uint` | `(optional bid)` | Full bid record by ID |
| `get-bid-for-vendor-on-project` | `project-id uint, vendor-id uint` | `(optional bid)` | Bid submitted by a specific vendor on a specific project |
| `get-performance-score` | `score-id uint` | `(optional score)` | Full performance score record by ID |
| `get-score-for-project-scorer` | `project-id uint, scorer principal` | `(optional score)` | Score submitted by a specific principal on a specific project |
| `get-audit-entry` | `audit-id uint` | `(optional audit)` | Single audit log entry by ID |
| `get-next-vendor-id` | — | `uint` | Next vendor ID that will be assigned |
| `get-next-project-id` | — | `uint` | Next project ID that will be assigned |
| `get-next-bid-id` | — | `uint` | Next bid ID that will be assigned |
| `get-next-score-id` | — | `uint` | Next score ID that will be assigned |
| `get-next-audit-id` | — | `uint` | Next audit log entry ID that will be assigned |
| `get-contract-owner` | — | `principal` | Contract owner principal |
| `is-bid-window-open` | `project-id uint` | `bool` | Whether the project is currently accepting bids |
| `get-project-status-label` | `status uint` | `(string-ascii 12)` | Human-readable label for a project status code |
| `get-vendor-status-label` | `status uint` | `(string-ascii 10)` | Human-readable label for a vendor status code |

---

## Project Lifecycle

The following diagram describes the valid state transitions for a project:

```
DRAFT --> OPEN --> EVALUATING --> AWARDED --> ACTIVE --> COMPLETE
  |         |
  +---------+--> CANCELLED
```

| Transition | Trigger Function | Authorized Caller |
|---|---|---|
| Draft to Open | `open-bidding` | Project creator |
| Open to Evaluating | `close-bidding` | Any principal (after window expires) |
| Evaluating to Awarded | `award-project` | Project creator |
| Awarded to Active | `start-project` | Project creator or selected vendor |
| Active to Complete | `complete-project` | Project creator |
| Draft or Open to Cancelled | `cancel-project` | Project creator |
| Any to Any (override) | `admin-set-project-status` | Contract owner |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for integration tests)
- [Git](https://git-scm.com/)

### Install Clarinet

**macOS via Homebrew:**

```bash
brew install clarinet
```

**Linux and Windows (via installer script):**

```bash
curl -L https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64.tar.gz | tar xz
sudo mv clarinet /usr/local/bin
```

Verify the installation:

```bash
clarinet --version
```

### Clone the Repository

```bash
git clone https://github.com/your-org/vendorseal.git
cd vendorseal
```

### Initialize the Clarinet Project

If starting from scratch:

```bash
clarinet new vendorseal
cd vendorseal
```

Place the contract source file in the `contracts/` directory:

```bash
cp path/to/vendor-seal.clar contracts/vendor-seal.clar
```

Register the contract in `Clarinet.toml`:

```toml
[contracts.vendor-seal]
path = "contracts/vendor-seal.clar"
clarity_version = 3
epoch = "3.0"
```

---

## Testing

### Check Syntax

```bash
clarinet check
```

### Launch the REPL

```bash
clarinet console
```

Inside the REPL you can call functions interactively. Example session:

```clarity
;; Register a vendor
(contract-call? .vendor-seal register-vendor "Acme Services" "Software Development")

;; Create a project
(contract-call? .vendor-seal create-project "Website Redesign" "Full redesign of the company website." u500000000)

;; Open bidding for 144 blocks (roughly 24 hours)
(contract-call? .vendor-seal open-bidding u1 u144)

;; Query the project
(contract-call? .vendor-seal get-project u1)
```

### Run Automated Tests

Place test files in the `tests/` directory following the Clarinet test format. Then run:

```bash
clarinet test
```

To run a specific test file:

```bash
clarinet test tests/vendor-seal.test.ts
```

---

## Deployment

### Local Devnet

Start a local Stacks devnet with Clarinet:

```bash
clarinet integrate
```

This launches a local Stacks node and Bitcoin node. The contract is automatically deployed based on `Clarinet.toml`. Use the local explorer at `http://localhost:8000` to inspect transactions.

### Testnet Deployment

1. Configure your deployer account in `settings/Testnet.toml` with a funded testnet address.

2. Deploy to testnet:

```bash
clarinet deployments generate --testnet
clarinet deployments apply --testnet
```

3. Confirm the deployment by checking the Stacks testnet explorer at `https://explorer.hiro.so/?chain=testnet`.

### Mainnet Deployment

1. Ensure your deployer wallet is funded with sufficient STX to cover deployment fees.

2. Generate the mainnet deployment plan:

```bash
clarinet deployments generate --mainnet
```

3. Review the generated plan in `deployments/` carefully before proceeding.

4. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

5. Confirm the deployed contract address on the Stacks mainnet explorer at `https://explorer.hiro.so`.

### Post-Deployment Checklist

- Verify `get-contract-owner` returns the expected deployer principal.
- Verify `get-next-vendor-id` returns `u1` (no vendors registered yet).
- Verify `get-next-project-id` returns `u1` (no projects created yet).
- Submit a test vendor registration on testnet to confirm write access.
- Confirm an audit log entry was recorded for the registration.

---

## Security Considerations

- **Contract owner key** — The deploying principal becomes the permanent contract owner with the ability to change vendor statuses and override project statuses. Secure this key with a hardware wallet or multisig arrangement.
- **Bid window integrity** — Bid window boundaries are enforced by Stacks block height, which cannot be manipulated by any single party.
- **No STX transfers** — This contract does not hold or transfer STX. The `budget-ustx` field is a reference value only. Payment settlement must be handled outside the contract or through a companion escrow contract.
- **Score manipulation** — Each principal may score a given project only once, and vendors cannot score themselves, limiting rating inflation.
- **Audit log is append-only** — The audit log uses monotonically incrementing IDs with no delete path, providing a tamper-evident record of all state changes.
- **One vendor per principal** — The `principal-to-vendor` map enforces a one-to-one relationship, preventing a single address from controlling multiple vendor profiles.

---

## License

This project is released under the MIT License. See `LICENSE` for details.