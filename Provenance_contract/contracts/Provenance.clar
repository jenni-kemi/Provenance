;; Provenance - Luxury Goods Authentication Network
;; Every luxury item carries a verifiable origin story, from haute couture to limited drops.
;; Brands register items, certifiers verify authenticity, and owners transfer goods on-chain.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-AUTHORIZED        (err u100))
(define-constant ERR-BRAND-NOT-FOUND       (err u101))
(define-constant ERR-BRAND-EXISTS          (err u102))
(define-constant ERR-ITEM-NOT-FOUND        (err u103))
(define-constant ERR-ITEM-EXISTS           (err u104))
(define-constant ERR-CERTIFIER-NOT-FOUND   (err u105))
(define-constant ERR-CERTIFIER-EXISTS      (err u106))
(define-constant ERR-NOT-ITEM-OWNER        (err u107))
(define-constant ERR-ITEM-STOLEN           (err u108))
(define-constant ERR-ALREADY-VERIFIED      (err u109))
(define-constant ERR-NOT-BRAND-ADMIN       (err u110))
(define-constant ERR-INVALID-STATUS        (err u111))
(define-constant ERR-TRANSFER-PENDING      (err u112))
(define-constant ERR-NO-PENDING-TRANSFER   (err u113))
(define-constant ERR-INVALID-RECIPIENT     (err u114))
(define-constant ERR-BRAND-SUSPENDED       (err u115))
(define-constant ERR-CERTIFIER-INACTIVE    (err u116))
(define-constant ERR-ITEM-NOT-VERIFIED     (err u117))
(define-constant ERR-INVALID-STRING        (err u118))
(define-constant ERR-ESCROW-NOT-FOUND      (err u119))
(define-constant ERR-ESCROW-EXISTS         (err u120))
(define-constant ERR-INSUFFICIENT-FUNDS    (err u121))
(define-constant ERR-ESCROW-EXPIRED        (err u122))
(define-constant ERR-ESCROW-NOT-EXPIRED    (err u123))

;; Item status codes
(define-constant STATUS-MINTED     u0)  ;; just registered, not yet verified
(define-constant STATUS-VERIFIED   u1)  ;; authenticity confirmed by a certifier
(define-constant STATUS-FLAGGED    u2)  ;; under review / dispute
(define-constant STATUS-STOLEN     u3)  ;; reported stolen
(define-constant STATUS-DESTROYED  u4)  ;; physically destroyed / delisted

;; Escrow state codes
(define-constant ESCROW-PENDING    u0)
(define-constant ESCROW-RELEASED   u1)
(define-constant ESCROW-REFUNDED   u2)

;; Escrow expiry: ~10 days at 1 block per 10 minutes
(define-constant ESCROW-EXPIRY-BLOCKS u1440)

;; ============================================================
;; DATA VARIABLES
;; ============================================================

(define-data-var next-item-id      uint u1)
(define-data-var next-brand-id     uint u1)
(define-data-var next-certifier-id uint u1)
(define-data-var next-escrow-id    uint u1)
(define-data-var protocol-fee-bps  uint u250)  ;; 2.5% default
(define-data-var treasury          principal CONTRACT-OWNER)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; --- Brands ---
;; Luxury houses / labels that register items
(define-map brands
  { brand-id: uint }
  {
    name:          (string-ascii 64),
    admin:         principal,
    website:       (string-ascii 256),
    active:        bool,
    item-count:    uint,
    registered-at: uint
  }
)

;; Reverse lookup: admin principal -> brand-id
(define-map brand-by-admin
  { admin: principal }
  { brand-id: uint }
)

;; --- Certifiers ---
;; Independent authenticators: auction houses, expert labs, brand-authorized agents
(define-map certifiers
  { certifier-id: uint }
  {
    name:          (string-ascii 64),
    certifier:     principal,
    active:        bool,
    verifications: uint,
    registered-at: uint
  }
)

(define-map certifier-by-principal
  { certifier: principal }
  { certifier-id: uint }
)

;; --- Items ---
;; Core record for each luxury good
(define-map items
  { item-id: uint }
  {
    brand-id:      uint,
    name:          (string-ascii 64),
    description:   (string-ascii 256),
    category:      (string-ascii 64),    ;; e.g. "handbag", "watch", "sneaker"
    serial-number: (string-ascii 64),    ;; manufacturer serial number
    metadata-uri:  (string-ascii 256),   ;; off-chain metadata (IPFS, Arweave, etc.)
    owner:         principal,
    status:        uint,
    certifier-id:  (optional uint),      ;; set once verified
    minted-at:     uint,
    verified-at:   (optional uint),
    edition:       (optional uint),      ;; for limited drops, e.g. 42 of 500
    edition-size:  (optional uint)
  }
)

;; Serial number uniqueness per brand
(define-map serial-index
  { brand-id: uint, serial-number: (string-ascii 64) }
  { item-id: uint }
)

;; --- Provenance Log ---
;; Immutable chain of custody: every ownership change or status event
(define-map provenance-log
  { item-id: uint, entry-index: uint }
  {
    action: (string-ascii 32),   ;; "minted","verified","transferred","flagged","stolen","destroyed"
    actor:  principal,
    from:   (optional principal),
    to:     (optional principal),
    note:   (string-ascii 128),
    block:  uint
  }
)

(define-map provenance-log-count
  { item-id: uint }
  { count: uint }
)

;; --- Pending Transfers ---
;; Two-step ownership transfer: offer -> accept
(define-map pending-transfers
  { item-id: uint }
  {
    from:       principal,
    to:         principal,
    offered-at: uint
  }
)

;; --- Escrows ---
;; Trustless STX purchase: buyer locks funds, seller confirms delivery
(define-map escrows
  { escrow-id: uint }
  {
    item-id:    uint,
    seller:     principal,
    buyer:      principal,
    amount:     uint,
    state:      uint,
    created-at: uint,
    expires-at: uint
  }
)

;; One active escrow per item at a time
(define-map item-escrow
  { item-id: uint }
  { escrow-id: uint }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (get-brand-id-by-admin (admin principal))
  (map-get? brand-by-admin { admin: admin })
)

(define-private (get-certifier-id-by-principal (who principal))
  (map-get? certifier-by-principal { certifier: who })
)

(define-private (append-provenance
    (item-id uint)
    (action  (string-ascii 32))
    (actor   principal)
    (from    (optional principal))
    (to      (optional principal))
    (note    (string-ascii 128))
  )
  (let (
    (current-count
      (default-to u0
        (get count (map-get? provenance-log-count { item-id: item-id }))))
  )
    (map-set provenance-log
      { item-id: item-id, entry-index: current-count }
      {
        action: action,
        actor:  actor,
        from:   from,
        to:     to,
        note:   note,
        block:  stacks-block-height
      }
    )
    (map-set provenance-log-count
      { item-id: item-id }
      { count: (+ current-count u1) }
    )
  )
)

(define-private (calculate-fee (amount uint))
  (/ (* amount (var-get protocol-fee-bps)) u10000)
)

;; ============================================================
;; BRAND MANAGEMENT
;; ============================================================

;; Register a new luxury brand. Caller becomes the brand admin.
(define-public (register-brand
    (name    (string-ascii 64))
    (website (string-ascii 256))
  )
  (let (
    (brand-id (var-get next-brand-id))
  )
    (asserts! (is-none (get-brand-id-by-admin tx-sender)) ERR-BRAND-EXISTS)
    (map-set brands
      { brand-id: brand-id }
      {
        name:          name,
        admin:         tx-sender,
        website:       website,
        active:        true,
        item-count:    u0,
        registered-at: stacks-block-height
      }
    )
    (map-set brand-by-admin { admin: tx-sender } { brand-id: brand-id })
    (var-set next-brand-id (+ brand-id u1))
    (ok brand-id)
  )
)

;; Transfer brand admin role to a new principal
(define-public (transfer-brand-admin
    (brand-id  uint)
    (new-admin principal)
  )
  (let (
    (brand (unwrap! (map-get? brands { brand-id: brand-id }) ERR-BRAND-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get admin brand)) ERR-NOT-BRAND-ADMIN)
    (asserts! (is-none (get-brand-id-by-admin new-admin)) ERR-BRAND-EXISTS)
    (map-delete brand-by-admin { admin: tx-sender })
    (map-set brand-by-admin { admin: new-admin } { brand-id: brand-id })
    (map-set brands { brand-id: brand-id } (merge brand { admin: new-admin }))
    (ok true)
  )
)

;; Contract owner can suspend or reinstate a brand
(define-public (set-brand-active
    (brand-id uint)
    (active   bool)
  )
  (let (
    (brand (unwrap! (map-get? brands { brand-id: brand-id }) ERR-BRAND-NOT-FOUND))
  )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set brands { brand-id: brand-id } (merge brand { active: active }))
    (ok true)
  )
)

;; ============================================================
;; CERTIFIER MANAGEMENT
;; ============================================================

;; Contract owner registers a trusted certifier
(define-public (register-certifier
    (name      (string-ascii 64))
    (certifier principal)
  )
  (let (
    (certifier-id (var-get next-certifier-id))
  )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (get-certifier-id-by-principal certifier)) ERR-CERTIFIER-EXISTS)
    (map-set certifiers
      { certifier-id: certifier-id }
      {
        name:          name,
        certifier:     certifier,
        active:        true,
        verifications: u0,
        registered-at: stacks-block-height
      }
    )
    (map-set certifier-by-principal { certifier: certifier } { certifier-id: certifier-id })
    (var-set next-certifier-id (+ certifier-id u1))
    (ok certifier-id)
  )
)

;; Contract owner activates or deactivates a certifier
(define-public (set-certifier-active
    (certifier-id uint)
    (active       bool)
  )
  (let (
    (cert (unwrap! (map-get? certifiers { certifier-id: certifier-id }) ERR-CERTIFIER-NOT-FOUND))
  )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set certifiers { certifier-id: certifier-id } (merge cert { active: active }))
    (ok true)
  )
)

;; ============================================================
;; ITEM REGISTRATION (brand admins only)
;; ============================================================

(define-public (register-item
    (name          (string-ascii 64))
    (description   (string-ascii 256))
    (category      (string-ascii 64))
    (serial-number (string-ascii 64))
    (metadata-uri  (string-ascii 256))
    (edition       (optional uint))
    (edition-size  (optional uint))
  )
  (let (
    (brand-info (unwrap! (get-brand-id-by-admin tx-sender) ERR-NOT-BRAND-ADMIN))
    (brand-id   (get brand-id brand-info))
    (brand      (unwrap! (map-get? brands { brand-id: brand-id }) ERR-BRAND-NOT-FOUND))
    (item-id    (var-get next-item-id))
  )
    (asserts! (get active brand) ERR-BRAND-SUSPENDED)
    ;; Enforce serial-number uniqueness within the brand
    (asserts!
      (is-none (map-get? serial-index { brand-id: brand-id, serial-number: serial-number }))
      ERR-ITEM-EXISTS
    )
    (map-set items
      { item-id: item-id }
      {
        brand-id:      brand-id,
        name:          name,
        description:   description,
        category:      category,
        serial-number: serial-number,
        metadata-uri:  metadata-uri,
        owner:         tx-sender,
        status:        STATUS-MINTED,
        certifier-id:  none,
        minted-at:     stacks-block-height,
        verified-at:   none,
        edition:       edition,
        edition-size:  edition-size
      }
    )
    (map-set serial-index
      { brand-id: brand-id, serial-number: serial-number }
      { item-id: item-id }
    )
    (map-set brands
      { brand-id: brand-id }
      (merge brand { item-count: (+ (get item-count brand) u1) })
    )
    (var-set next-item-id (+ item-id u1))
    (append-provenance item-id "minted" tx-sender none (some tx-sender) "Item registered by brand")
    (ok item-id)
  )
)

;; Brand admin can update the off-chain metadata URI while the item is not flagged/stolen/destroyed
(define-public (update-metadata-uri
    (item-id      uint)
    (metadata-uri (string-ascii 256))
  )
  (let (
    (item       (unwrap! (map-get? items { item-id: item-id }) ERR-ITEM-NOT-FOUND))
    (brand-info (unwrap! (get-brand-id-by-admin tx-sender) ERR-NOT-BRAND-ADMIN))
    (brand-id   (get brand-id brand-info))
  )
    (asserts! (is-eq brand-id (get brand-id item)) ERR-NOT-BRAND-ADMIN)
    (asserts!
      (or
        (is-eq (get status item) STATUS-MINTED)
        (is-eq (get status item) STATUS-VERIFIED)
      )
      ERR-INVALID-STATUS
    )
    (map-set items { item-id: item-id } (merge item { metadata-uri: metadata-uri }))
    (ok true)
  )
)

;; ============================================================
;; VERIFICATION (registered certifiers only)
;; ============================================================

;; Certifier attests to an item's authenticity
(define-public (verify-item
    (item-id uint)
    (note    (string-ascii 128))
  )
  (let (
    (cert-info    (unwrap! (get-certifier-id-by-principal tx-sender) ERR-CERTIFIER-NOT-FOUND))
    (certifier-id (get certifier-id cert-info))
    (cert         (unwrap! (map-get? certifiers { certifier-id: certifier-id }) ERR-CERTIFIER-NOT-FOUND))
    (item         (unwrap! (map-get? items { item-id: item-id }) ERR-ITEM-NOT-FOUND))
  )
    (asserts! (get active cert) ERR-CERTIFIER-INACTIVE)
    (asserts! (is-eq (get status item) STATUS-MINTED) ERR-ALREADY-VERIFIED)
    (map-set items
      { item-id: item-id }
      (merge item {
        status:       STATUS-VERIFIED,
        certifier-id: (some certifier-id),
        verified-at:  (some stacks-block-height)
      })
    )
    (map-set certifiers
      { certifier-id: certifier-id }
      (merge cert { verifications: (+ (get verifications cert) u1) })
    )
    (append-provenance item-id "verified" tx-sender none none note)
    (ok true)
  )
)

;; ============================================================
;; STATUS MANAGEMENT
;; ============================================================

;; Current owner can report an item stolen
(define-public (report-stolen
    (item-id uint)
    (note    (string-ascii 128))
  )
  (let (
    (item (unwrap! (map-get? items { item-id: item-id }) ERR-ITEM-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner item)) ERR-NOT-ITEM-OWNER)
    (asserts! (not (is-eq (get status item) STATUS-DESTROYED)) ERR-INVALID-STATUS)
    (map-set items { item-id: item-id } (merge item { status: STATUS-STOLEN }))
    (append-provenance item-id "stolen" tx-sender (some tx-sender) none note)
    (ok true)
  )
)

;; Current owner or brand admin can flag an item for review
(define-public (flag-item
    (item-id uint)
    (note    (string-ascii 128))
  )
  (let (
    (item       (unwrap! (map-get? items { item-id: item-id }) ERR-ITEM-NOT-FOUND))
    (brand-info (get-brand-id-by-admin tx-sender))
    (is-owner   (is-eq tx-sender (get owner item)))
    (is-brand   (and
                  (is-some brand-info)
                  (is-eq
                    (get brand-id (unwrap-panic brand-info))
                    (get brand-id item)
                  )
                ))
  )
    (asserts! (or is-owner is-brand) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq (get status item) STATUS-DESTROYED)) ERR-INVALID-STATUS)
    (map-set items { item-id: item-id } (merge item { status: STATUS-FLAGGED }))
    (append-provenance item-id "flagged" tx-sender none none note)
    (ok true)
  )
)

;; Contract owner resolves a dispute and clears the flag
(define-public (clear-flag
    (item-id uint)
    (note    (string-ascii 128))
  )
  (let (
    (item       (unwrap! (map-get? items { item-id: item-id }) ERR-ITEM-NOT-FOUND))
    (new-status (if (is-some (get certifier-id item)) STATUS-VERIFIED STATUS-MINTED))
  )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status item) STATUS-FLAGGED) ERR-INVALID-STATUS)
    (map-set items { item-id: item-id } (merge item { status: new-status }))
    (append-provenance item-id "flag-cleared" tx-sender none none note)
    (ok true)
  )
)

;; Brand admin marks an item as destroyed (physical destruction or permanent delisting)
(define-public (destroy-item
    (item-id uint)
    (note    (string-ascii 128))
  )
  (let (
    (item       (unwrap! (map-get? items { item-id: item-id }) ERR-ITEM-NOT-FOUND))
    (brand-info (unwrap! (get-brand-id-by-admin tx-sender) ERR-NOT-BRAND-ADMIN))
    (brand-id   (get brand-id brand-info))
  )
    (asserts! (is-eq brand-id (get brand-id item)) ERR-NOT-BRAND-ADMIN)
    (asserts! (not (is-eq (get status item) STATUS-DESTROYED)) ERR-INVALID-STATUS)
    (map-set items { item-id: item-id } (merge item { status: STATUS-DESTROYED }))
    (append-provenance item-id "destroyed" tx-sender none none note)
    (ok true)
  )
)

;; ============================================================
;; OWNERSHIP TRANSFER (two-step: offer -> accept)
;; Only verified items can be transferred to protect buyers.
;; ============================================================

;; Step 1 - Owner offers transfer to a specific recipient
(define-public (offer-transfer
    (item-id   uint)
    (recipient principal)
  )
  (let (
    (item (unwrap! (map-get? items { item-id: item-id }) ERR-ITEM-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner item)) ERR-NOT-ITEM-OWNER)
    (asserts! (is-eq (get status item) STATUS-VERIFIED) ERR-ITEM-NOT-VERIFIED)
    (asserts! (not (is-eq recipient tx-sender)) ERR-INVALID-RECIPIENT)
    (asserts! (is-none (map-get? pending-transfers { item-id: item-id })) ERR-TRANSFER-PENDING)
    (map-set pending-transfers
      { item-id: item-id }
      { from: tx-sender, to: recipient, offered-at: stacks-block-height }
    )
    (ok true)
  )
)

;; Step 2 - Recipient accepts the transfer
(define-public (accept-transfer (item-id uint))
  (let (
    (pending (unwrap! (map-get? pending-transfers { item-id: item-id }) ERR-NO-PENDING-TRANSFER))
    (item    (unwrap! (map-get? items { item-id: item-id }) ERR-ITEM-NOT-FOUND))
    (from    (get from pending))
    (to      (get to   pending))
  )
    (asserts! (is-eq tx-sender to) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status item) STATUS-VERIFIED) ERR-ITEM-NOT-VERIFIED)
    (map-set items { item-id: item-id } (merge item { owner: to }))
    (map-delete pending-transfers { item-id: item-id })
    (append-provenance item-id "transferred" to (some from) (some to) "Ownership accepted")
    (ok true)
  )
)

;; Sender cancels a pending transfer offer
(define-public (cancel-transfer (item-id uint))
  (let (
    (pending (unwrap! (map-get? pending-transfers { item-id: item-id }) ERR-NO-PENDING-TRANSFER))
  )
    (asserts! (is-eq tx-sender (get from pending)) ERR-NOT-AUTHORIZED)
    (map-delete pending-transfers { item-id: item-id })
    (append-provenance item-id "transfer-cancelled" tx-sender none none "Transfer offer cancelled")
    (ok true)
  )
)

;; ============================================================
;; ESCROW: trustless STX purchase
;; Buyer locks STX; seller releases to transfer ownership.
;; Expired escrows can be refunded by the buyer.
;; ============================================================

;; Buyer opens an escrow for a specific item
(define-public (open-escrow
    (item-id uint)
    (amount  uint)
  )
  (let (
    (item      (unwrap! (map-get? items { item-id: item-id }) ERR-ITEM-NOT-FOUND))
    (escrow-id (var-get next-escrow-id))
    (expires   (+ stacks-block-height ESCROW-EXPIRY-BLOCKS))
  )
    (asserts! (is-eq (get status item) STATUS-VERIFIED) ERR-ITEM-NOT-VERIFIED)
    (asserts! (not (is-eq tx-sender (get owner item))) ERR-INVALID-RECIPIENT)
    (asserts! (is-none (map-get? item-escrow { item-id: item-id })) ERR-ESCROW-EXISTS)
    (asserts! (> amount u0) ERR-INSUFFICIENT-FUNDS)
    ;; Lock STX in the contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (map-set escrows
      { escrow-id: escrow-id }
      {
        item-id:    item-id,
        seller:     (get owner item),
        buyer:      tx-sender,
        amount:     amount,
        state:      ESCROW-PENDING,
        created-at: stacks-block-height,
        expires-at: expires
      }
    )
    (map-set item-escrow { item-id: item-id } { escrow-id: escrow-id })
    (var-set next-escrow-id (+ escrow-id u1))
    (ok escrow-id)
  )
)

;; Seller releases the escrow: confirms deal, receives payment, transfers ownership
(define-public (release-escrow (escrow-id uint))
  (let (
    (escrow  (unwrap! (map-get? escrows { escrow-id: escrow-id }) ERR-ESCROW-NOT-FOUND))
    (item-id (get item-id escrow))
    (item    (unwrap! (map-get? items { item-id: item-id }) ERR-ITEM-NOT-FOUND))
    (amount  (get amount escrow))
    (fee     (calculate-fee amount))
    (payout  (- amount fee))
    (seller  (get seller escrow))
    (buyer   (get buyer  escrow))
  )
    (asserts! (is-eq tx-sender seller) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get state escrow) ESCROW-PENDING) ERR-INVALID-STATUS)
    (asserts! (<= stacks-block-height (get expires-at escrow)) ERR-ESCROW-EXPIRED)
    ;; Pay the seller
    (try! (as-contract (stx-transfer? payout tx-sender seller)))
    ;; Collect protocol fee
    (if (> fee u0)
      (try! (as-contract (stx-transfer? fee tx-sender (var-get treasury))))
      true
    )
    ;; Transfer item ownership to buyer
    (map-set items { item-id: item-id } (merge item { owner: buyer }))
    ;; Finalize escrow
    (map-set escrows { escrow-id: escrow-id } (merge escrow { state: ESCROW-RELEASED }))
    (map-delete item-escrow { item-id: item-id })
    (append-provenance item-id "transferred" buyer (some seller) (some buyer) "Escrow released")
    (ok true)
  )
)

;; Buyer reclaims STX after escrow expires without seller action
(define-public (refund-escrow (escrow-id uint))
  (let (
    (escrow  (unwrap! (map-get? escrows { escrow-id: escrow-id }) ERR-ESCROW-NOT-FOUND))
    (item-id (get item-id escrow))
    (buyer   (get buyer escrow))
    (amount  (get amount escrow))
  )
    (asserts! (is-eq tx-sender buyer) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get state escrow) ESCROW-PENDING) ERR-INVALID-STATUS)
    (asserts! (> stacks-block-height (get expires-at escrow)) ERR-ESCROW-NOT-EXPIRED)
    (try! (as-contract (stx-transfer? amount tx-sender buyer)))
    (map-set escrows { escrow-id: escrow-id } (merge escrow { state: ESCROW-REFUNDED }))
    (map-delete item-escrow { item-id: item-id })
    (ok true)
  )
)

;; Contract owner cancels escrow for dispute resolution and refunds buyer
(define-public (cancel-escrow
    (escrow-id uint)
    (note      (string-ascii 128))
  )
  (let (
    (escrow  (unwrap! (map-get? escrows { escrow-id: escrow-id }) ERR-ESCROW-NOT-FOUND))
    (item-id (get item-id escrow))
    (buyer   (get buyer escrow))
    (amount  (get amount escrow))
  )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get state escrow) ESCROW-PENDING) ERR-INVALID-STATUS)
    (try! (as-contract (stx-transfer? amount tx-sender buyer)))
    (map-set escrows { escrow-id: escrow-id } (merge escrow { state: ESCROW-REFUNDED }))
    (map-delete item-escrow { item-id: item-id })
    (append-provenance item-id "escrow-cancelled" tx-sender none none note)
    (ok true)
  )
)

;; ============================================================
;; PROTOCOL ADMIN
;; ============================================================

;; Update the protocol fee (capped at 10%)
(define-public (set-protocol-fee-bps (bps uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (<= bps u1000) ERR-INVALID-STATUS)
    (var-set protocol-fee-bps bps)
    (ok true)
  )
)

;; Update the treasury address that receives protocol fees
(define-public (set-treasury (new-treasury principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (var-set treasury new-treasury)
    (ok true)
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

(define-read-only (get-item (item-id uint))
  (map-get? items { item-id: item-id })
)

(define-read-only (get-brand (brand-id uint))
  (map-get? brands { brand-id: brand-id })
)

(define-read-only (get-brand-for-admin (admin principal))
  (match (get-brand-id-by-admin admin)
    info (map-get? brands { brand-id: (get brand-id info) })
    none
  )
)

(define-read-only (get-certifier (certifier-id uint))
  (map-get? certifiers { certifier-id: certifier-id })
)

(define-read-only (get-certifier-for-principal (who principal))
  (match (get-certifier-id-by-principal who)
    info (map-get? certifiers { certifier-id: (get certifier-id info) })
    none
  )
)

(define-read-only (get-escrow (escrow-id uint))
  (map-get? escrows { escrow-id: escrow-id })
)

(define-read-only (get-item-escrow (item-id uint))
  (match (map-get? item-escrow { item-id: item-id })
    entry (map-get? escrows { escrow-id: (get escrow-id entry) })
    none
  )
)

(define-read-only (get-pending-transfer (item-id uint))
  (map-get? pending-transfers { item-id: item-id })
)

(define-read-only (get-provenance-entry (item-id uint) (entry-index uint))
  (map-get? provenance-log { item-id: item-id, entry-index: entry-index })
)

(define-read-only (get-provenance-count (item-id uint))
  (default-to u0
    (get count (map-get? provenance-log-count { item-id: item-id }))
  )
)

;; Look up an item by brand + manufacturer serial number
(define-read-only (lookup-item-by-serial
    (brand-id      uint)
    (serial-number (string-ascii 64))
  )
  (match (map-get? serial-index { brand-id: brand-id, serial-number: serial-number })
    entry (map-get? items { item-id: (get item-id entry) })
    none
  )
)

(define-read-only (get-item-status (item-id uint))
  (match (map-get? items { item-id: item-id })
    item (some (get status item))
    none
  )
)

;; Convenience check: returns true only if the item is in VERIFIED status
(define-read-only (is-item-authentic (item-id uint))
  (match (map-get? items { item-id: item-id })
    item (is-eq (get status item) STATUS-VERIFIED)
    false
  )
)

(define-read-only (get-next-item-id)
  (var-get next-item-id)
)

(define-read-only (get-next-brand-id)
  (var-get next-brand-id)
)

(define-read-only (get-next-certifier-id)
  (var-get next-certifier-id)
)

(define-read-only (get-protocol-fee-bps)
  (var-get protocol-fee-bps)
)

(define-read-only (get-treasury)
  (var-get treasury)
)
