;; Risk Pool Contract - Smart contract managing community insurance pools
;; Provides pool creation, member management, premium collection, and fund distribution

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_POOL_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_MEMBER (err u102))
(define-constant ERR_NOT_MEMBER (err u103))
(define-constant ERR_INSUFFICIENT_FUNDS (err u104))
(define-constant ERR_POOL_INACTIVE (err u105))
(define-constant ERR_INVALID_AMOUNT (err u106))
(define-constant ERR_POOL_FULL (err u107))
(define-constant ERR_INVALID_PARAMETERS (err u108))
(define-constant ERR_PREMIUM_NOT_DUE (err u109))
(define-constant ERR_CLAIM_EXISTS (err u110))

;; Pool status constants
(define-constant POOL_ACTIVE u1)
(define-constant POOL_INACTIVE u2)
(define-constant POOL_CLOSED u3)

;; Pool data structure
(define-map pools
  { pool-id: uint }
  {
    creator: principal,
    name: (string-ascii 50),
    description: (string-ascii 200),
    max-members: uint,
    current-members: uint,
    premium-amount: uint,
    premium-period: uint,
    total-funds: uint,
    status: uint,
    created-at: uint,
    last-distribution: uint
  }
)

;; Member data structure
(define-map pool-members
  { pool-id: uint, member: principal }
  {
    joined-at: uint,
    last-premium-paid: uint,
    total-premiums-paid: uint,
    claims-submitted: uint,
    reputation-score: uint,
    is-active: bool
  }
)

;; Pool balances
(define-map pool-balances
  { pool-id: uint }
  { balance: uint }
)

;; Member balances in pools
(define-map member-balances
  { pool-id: uint, member: principal }
  { balance: uint }
)

;; Pool counter for unique IDs
(define-data-var pool-counter uint u0)

;; Contract owner
(define-data-var contract-owner principal tx-sender)

;; Platform fee percentage (in basis points, 100 = 1%)
(define-data-var platform-fee uint u250)

;; Create a new insurance pool
(define-public (create-pool 
  (name (string-ascii 50))
  (description (string-ascii 200))
  (max-members uint)
  (premium-amount uint)
  (premium-period uint)
)
  (let (
    (new-pool-id (+ (var-get pool-counter) u1))
  )
    (asserts! (> premium-amount u0) ERR_INVALID_AMOUNT)
    (asserts! (> max-members u0) ERR_INVALID_PARAMETERS)
    (asserts! (> premium-period u0) ERR_INVALID_PARAMETERS)
    
    (map-set pools
      { pool-id: new-pool-id }
      {
        creator: tx-sender,
        name: name,
        description: description,
        max-members: max-members,
        current-members: u0,
        premium-amount: premium-amount,
        premium-period: premium-period,
        total-funds: u0,
        status: POOL_ACTIVE,
        created-at: block-height,
        last-distribution: block-height
      }
    )
    
    (map-set pool-balances
      { pool-id: new-pool-id }
      { balance: u0 }
    )
    
    (var-set pool-counter new-pool-id)
    (ok new-pool-id)
  )
)

;; Join an insurance pool
(define-public (join-pool (pool-id uint))
  (let (
    (pool-data (unwrap! (map-get? pools { pool-id: pool-id }) ERR_POOL_NOT_FOUND))
    (premium (get premium-amount pool-data))
  )
    (asserts! (is-eq (get status pool-data) POOL_ACTIVE) ERR_POOL_INACTIVE)
    (asserts! (< (get current-members pool-data) (get max-members pool-data)) ERR_POOL_FULL)
    (asserts! (is-none (map-get? pool-members { pool-id: pool-id, member: tx-sender })) ERR_ALREADY_MEMBER)
    
    ;; Transfer premium to contract
    (try! (stx-transfer? premium tx-sender (as-contract tx-sender)))
    
    ;; Add member to pool
    (map-set pool-members
      { pool-id: pool-id, member: tx-sender }
      {
        joined-at: block-height,
        last-premium-paid: block-height,
        total-premiums-paid: premium,
        claims-submitted: u0,
        reputation-score: u100,
        is-active: true
      }
    )
    
    ;; Update member balance
    (map-set member-balances
      { pool-id: pool-id, member: tx-sender }
      { balance: premium }
    )
    
    ;; Update pool data
    (map-set pools
      { pool-id: pool-id }
      (merge pool-data {
        current-members: (+ (get current-members pool-data) u1),
        total-funds: (+ (get total-funds pool-data) premium)
      })
    )
    
    ;; Update pool balance
    (let (
      (current-balance (default-to u0 (get balance (map-get? pool-balances { pool-id: pool-id }))))
    )
      (map-set pool-balances
        { pool-id: pool-id }
        { balance: (+ current-balance premium) }
      )
    )
    
    (ok true)
  )
)

;; Pay premium for existing pool membership
(define-public (pay-premium (pool-id uint))
  (let (
    (pool-data (unwrap! (map-get? pools { pool-id: pool-id }) ERR_POOL_NOT_FOUND))
    (member-data (unwrap! (map-get? pool-members { pool-id: pool-id, member: tx-sender }) ERR_NOT_MEMBER))
    (premium (get premium-amount pool-data))
    (premium-due (+ (get last-premium-paid member-data) (get premium-period pool-data)))
  )
    (asserts! (is-eq (get status pool-data) POOL_ACTIVE) ERR_POOL_INACTIVE)
    (asserts! (get is-active member-data) ERR_NOT_MEMBER)
    (asserts! (>= block-height premium-due) ERR_PREMIUM_NOT_DUE)
    
    ;; Transfer premium to contract
    (try! (stx-transfer? premium tx-sender (as-contract tx-sender)))
    
    ;; Update member data
    (map-set pool-members
      { pool-id: pool-id, member: tx-sender }
      (merge member-data {
        last-premium-paid: block-height,
        total-premiums-paid: (+ (get total-premiums-paid member-data) premium)
      })
    )
    
    ;; Update member balance
    (let (
      (current-balance (default-to u0 (get balance (map-get? member-balances { pool-id: pool-id, member: tx-sender }))))
    )
      (map-set member-balances
        { pool-id: pool-id, member: tx-sender }
        { balance: (+ current-balance premium) }
      )
    )
    
    ;; Update pool data
    (map-set pools
      { pool-id: pool-id }
      (merge pool-data {
        total-funds: (+ (get total-funds pool-data) premium)
      })
    )
    
    ;; Update pool balance
    (let (
      (current-balance (default-to u0 (get balance (map-get? pool-balances { pool-id: pool-id }))))
    )
      (map-set pool-balances
        { pool-id: pool-id }
        { balance: (+ current-balance premium) }
      )
    )
    
    (ok true)
  )
)

;; Process a claim payout (called by claim validation contract)
(define-public (process-payout (pool-id uint) (member principal) (amount uint))
  (let (
    (pool-data (unwrap! (map-get? pools { pool-id: pool-id }) ERR_POOL_NOT_FOUND))
    (member-data (unwrap! (map-get? pool-members { pool-id: pool-id, member: member }) ERR_NOT_MEMBER))
    (pool-balance (default-to u0 (get balance (map-get? pool-balances { pool-id: pool-id }))))
  )
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED) ;; Only authorized contracts can call
    (asserts! (>= pool-balance amount) ERR_INSUFFICIENT_FUNDS)
    
    ;; Transfer payout to member
    (try! (as-contract (stx-transfer? amount tx-sender member)))
    
    ;; Update pool balance
    (map-set pool-balances
      { pool-id: pool-id }
      { balance: (- pool-balance amount) }
    )
    
    ;; Update pool total funds
    (map-set pools
      { pool-id: pool-id }
      (merge pool-data {
        total-funds: (- (get total-funds pool-data) amount)
      })
    )
    
    (ok true)
  )
)

;; Distribute profits to pool members
(define-public (distribute-profits (pool-id uint))
  (let (
    (pool-data (unwrap! (map-get? pools { pool-id: pool-id }) ERR_POOL_NOT_FOUND))
    (pool-balance (default-to u0 (get balance (map-get? pool-balances { pool-id: pool-id }))))
    (platform-fee-amount (/ (* pool-balance (var-get platform-fee)) u10000))
    (distributable-amount (- pool-balance platform-fee-amount))
    (per-member-share (/ distributable-amount (get current-members pool-data)))
  )
    (asserts! (is-eq tx-sender (get creator pool-data)) ERR_UNAUTHORIZED)
    (asserts! (> pool-balance u0) ERR_INSUFFICIENT_FUNDS)
    (asserts! (>= block-height (+ (get last-distribution pool-data) u1000)) ERR_UNAUTHORIZED) ;; Minimum 1000 blocks between distributions
    
    ;; Transfer platform fee to contract owner
    (try! (as-contract (stx-transfer? platform-fee-amount tx-sender (var-get contract-owner))))
    
    ;; Update pool data
    (map-set pools
      { pool-id: pool-id }
      (merge pool-data {
        last-distribution: block-height,
        total-funds: (- (get total-funds pool-data) pool-balance)
      })
    )
    
    ;; Reset pool balance after distribution
    (map-set pool-balances
      { pool-id: pool-id }
      { balance: u0 }
    )
    
    (ok { distributed: distributable-amount, per-member: per-member-share, platform-fee: platform-fee-amount })
  )
)

;; Leave a pool (forfeit remaining balance)
(define-public (leave-pool (pool-id uint))
  (let (
    (pool-data (unwrap! (map-get? pools { pool-id: pool-id }) ERR_POOL_NOT_FOUND))
    (member-data (unwrap! (map-get? pool-members { pool-id: pool-id, member: tx-sender }) ERR_NOT_MEMBER))
  )
    (asserts! (get is-active member-data) ERR_NOT_MEMBER)
    
    ;; Deactivate member
    (map-set pool-members
      { pool-id: pool-id, member: tx-sender }
      (merge member-data { is-active: false })
    )
    
    ;; Update pool member count
    (map-set pools
      { pool-id: pool-id }
      (merge pool-data {
        current-members: (- (get current-members pool-data) u1)
      })
    )
    
    (ok true)
  )
)

;; Read-only functions

;; Get pool information
(define-read-only (get-pool-info (pool-id uint))
  (map-get? pools { pool-id: pool-id })
)

;; Get member information
(define-read-only (get-member-info (pool-id uint) (member principal))
  (map-get? pool-members { pool-id: pool-id, member: member })
)

;; Get pool balance
(define-read-only (get-pool-balance (pool-id uint))
  (default-to u0 (get balance (map-get? pool-balances { pool-id: pool-id })))
)

;; Get member balance in pool
(define-read-only (get-member-balance (pool-id uint) (member principal))
  (default-to u0 (get balance (map-get? member-balances { pool-id: pool-id, member: member })))
)

;; Get current pool count
(define-read-only (get-pool-count)
  (var-get pool-counter)
)

;; Check if user is member of pool
(define-read-only (is-pool-member (pool-id uint) (member principal))
  (match (map-get? pool-members { pool-id: pool-id, member: member })
    member-data (get is-active member-data)
    false
  )
)

;; Calculate premium due date
(define-read-only (get-premium-due-date (pool-id uint) (member principal))
  (match (map-get? pool-members { pool-id: pool-id, member: member })
    member-data (
      match (map-get? pools { pool-id: pool-id })
        pool-data (some (+ (get last-premium-paid member-data) (get premium-period pool-data)))
        none
    )
    none
  )
)

;; Administrative functions

;; Update platform fee (only contract owner)
(define-public (update-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (<= new-fee u1000) ERR_INVALID_PARAMETERS) ;; Max 10% fee
    (var-set platform-fee new-fee)
    (ok true)
  )
)

;; Transfer contract ownership
(define-public (transfer-ownership (new-owner principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (var-set contract-owner new-owner)
    (ok true)
  )
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (var-get contract-owner)
)

;; Get platform fee
(define-read-only (get-platform-fee)
  (var-get platform-fee)
)

