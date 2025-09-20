;; Claim Validation Contract - Decentralized claim assessment and validation system
;; Handles claim submission, validator assignment, consensus building, and payout processing

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_CLAIM_NOT_FOUND (err u201))
(define-constant ERR_VALIDATOR_NOT_FOUND (err u202))
(define-constant ERR_ALREADY_VALIDATED (err u203))
(define-constant ERR_INSUFFICIENT_VALIDATORS (err u204))
(define-constant ERR_INVALID_CLAIM_AMOUNT (err u205))
(define-constant ERR_CLAIM_EXPIRED (err u206))
(define-constant ERR_VALIDATOR_NOT_ELIGIBLE (err u207))
(define-constant ERR_CONSENSUS_NOT_REACHED (err u208))
(define-constant ERR_CLAIM_ALREADY_PROCESSED (err u209))
(define-constant ERR_INVALID_EVIDENCE (err u210))
(define-constant ERR_VALIDATOR_ALREADY_EXISTS (err u211))
(define-constant ERR_INSUFFICIENT_STAKE (err u212))

;; Claim status constants
(define-constant CLAIM_PENDING u1)
(define-constant CLAIM_UNDER_REVIEW u2)
(define-constant CLAIM_APPROVED u3)
(define-constant CLAIM_REJECTED u4)
(define-constant CLAIM_EXPIRED u5)

;; Validator status constants
(define-constant VALIDATOR_ACTIVE u1)
(define-constant VALIDATOR_INACTIVE u2)
(define-constant VALIDATOR_SUSPENDED u3)

;; Voting options
(define-constant VOTE_APPROVE u1)
(define-constant VOTE_REJECT u2)
(define-constant VOTE_ABSTAIN u3)

;; Claim data structure
(define-map claims
  { claim-id: uint }
  {
    pool-id: uint,
    claimant: principal,
    amount: uint,
    description: (string-ascii 200),
    evidence-hash: (string-ascii 64),
    submitted-at: uint,
    expires-at: uint,
    status: uint,
    required-validators: uint,
    total-votes: uint,
    approve-votes: uint,
    reject-votes: uint,
    processed-at: uint
  }
)

;; Validator data structure
(define-map validators
  { validator: principal }
  {
    reputation-score: uint,
    total-validations: uint,
    successful-validations: uint,
    stake-amount: uint,
    status: uint,
    registered-at: uint,
    last-active: uint
  }
)

;; Claim validations (votes)
(define-map claim-validations
  { claim-id: uint, validator: principal }
  {
    vote: uint,
    rationale: (string-ascii 200),
    submitted-at: uint,
    stake-weight: uint
  }
)

;; Validator assignments for claims
(define-map claim-assignments
  { claim-id: uint, validator: principal }
  {
    assigned-at: uint,
    is-active: bool
  }
)

;; Claim counter for unique IDs
(define-data-var claim-counter uint u0)

;; Contract owner
(define-data-var contract-owner principal tx-sender)

;; Minimum validator stake requirement
(define-data-var min-validator-stake uint u1000000)

;; Minimum validators required per claim
(define-data-var min-validators-per-claim uint u3)

;; Claim review period (blocks)
(define-data-var claim-review-period uint u1440) ;; ~24 hours at 1 block per minute

;; Consensus threshold percentage (in basis points)
(define-data-var consensus-threshold uint u6000) ;; 60%

;; Register as a validator
(define-public (register-validator (stake-amount uint))
  (begin
    (asserts! (>= stake-amount (var-get min-validator-stake)) ERR_INSUFFICIENT_STAKE)
    (asserts! (is-none (map-get? validators { validator: tx-sender })) ERR_VALIDATOR_ALREADY_EXISTS)
    
    ;; Transfer stake to contract
    (try! (stx-transfer? stake-amount tx-sender (as-contract tx-sender)))
    
    ;; Register validator
    (map-set validators
      { validator: tx-sender }
      {
        reputation-score: u100,
        total-validations: u0,
        successful-validations: u0,
        stake-amount: stake-amount,
        status: VALIDATOR_ACTIVE,
        registered-at: block-height,
        last-active: block-height
      }
    )
    
    (ok true)
  )
)

;; Submit a claim for validation
(define-public (submit-claim 
  (pool-id uint)
  (amount uint)
  (description (string-ascii 200))
  (evidence-hash (string-ascii 64))
)
  (let (
    (new-claim-id (+ (var-get claim-counter) u1))
    (expires-at (+ block-height (var-get claim-review-period)))
    (required-validators (var-get min-validators-per-claim))
  )
    (asserts! (> amount u0) ERR_INVALID_CLAIM_AMOUNT)
    (asserts! (> (len evidence-hash) u0) ERR_INVALID_EVIDENCE)
    
    ;; Create claim
    (map-set claims
      { claim-id: new-claim-id }
      {
        pool-id: pool-id,
        claimant: tx-sender,
        amount: amount,
        description: description,
        evidence-hash: evidence-hash,
        submitted-at: block-height,
        expires-at: expires-at,
        status: CLAIM_PENDING,
        required-validators: required-validators,
        total-votes: u0,
        approve-votes: u0,
        reject-votes: u0,
        processed-at: u0
      }
    )
    
    (var-set claim-counter new-claim-id)
    (ok new-claim-id)
  )
)

;; Assign validators to a claim
(define-public (assign-validators (claim-id uint) (validator-list (list 10 principal)))
  (let (
    (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
  )
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status claim-data) CLAIM_PENDING) ERR_CLAIM_ALREADY_PROCESSED)
    (asserts! (< block-height (get expires-at claim-data)) ERR_CLAIM_EXPIRED)
    
    ;; Assign validators
    (try! (fold assign-validator-to-claim validator-list (ok claim-id)))
    
    ;; Update claim status to under review
    (map-set claims
      { claim-id: claim-id }
      (merge claim-data { status: CLAIM_UNDER_REVIEW })
    )
    
    (ok true)
  )
)

;; Helper function to assign a single validator to a claim
(define-private (assign-validator-to-claim (validator principal) (prev-result (response uint uint)))
  (match prev-result
    ok-claim-id (
      let (
        (validator-data (unwrap! (map-get? validators { validator: validator }) ERR_VALIDATOR_NOT_FOUND))
      )
        (asserts! (is-eq (get status validator-data) VALIDATOR_ACTIVE) ERR_VALIDATOR_NOT_ELIGIBLE)
        
        (map-set claim-assignments
          { claim-id: ok-claim-id, validator: validator }
          {
            assigned-at: block-height,
            is-active: true
          }
        )
        
        (ok ok-claim-id)
      )
    err-val (err err-val)
  )
)

;; Submit validation for a claim
(define-public (submit-validation 
  (claim-id uint)
  (vote uint)
  (rationale (string-ascii 200))
)
  (let (
    (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
    (validator-data (unwrap! (map-get? validators { validator: tx-sender }) ERR_VALIDATOR_NOT_FOUND))
    (assignment (unwrap! (map-get? claim-assignments { claim-id: claim-id, validator: tx-sender }) ERR_UNAUTHORIZED))
  )
    (asserts! (is-eq (get status claim-data) CLAIM_UNDER_REVIEW) ERR_CLAIM_ALREADY_PROCESSED)
    (asserts! (< block-height (get expires-at claim-data)) ERR_CLAIM_EXPIRED)
    (asserts! (get is-active assignment) ERR_UNAUTHORIZED)
    (asserts! (is-none (map-get? claim-validations { claim-id: claim-id, validator: tx-sender })) ERR_ALREADY_VALIDATED)
    (asserts! (or (is-eq vote VOTE_APPROVE) (or (is-eq vote VOTE_REJECT) (is-eq vote VOTE_ABSTAIN))) ERR_UNAUTHORIZED)
    
    ;; Calculate stake weight for voting
    (let (
      (stake-weight (get stake-amount validator-data))
      (new-total-votes (+ (get total-votes claim-data) u1))
      (new-approve-votes (if (is-eq vote VOTE_APPROVE) (+ (get approve-votes claim-data) u1) (get approve-votes claim-data)))
      (new-reject-votes (if (is-eq vote VOTE_REJECT) (+ (get reject-votes claim-data) u1) (get reject-votes claim-data)))
    )
      ;; Record validation
      (map-set claim-validations
        { claim-id: claim-id, validator: tx-sender }
        {
          vote: vote,
          rationale: rationale,
          submitted-at: block-height,
          stake-weight: stake-weight
        }
      )
      
      ;; Update claim vote counts
      (map-set claims
        { claim-id: claim-id }
        (merge claim-data {
          total-votes: new-total-votes,
          approve-votes: new-approve-votes,
          reject-votes: new-reject-votes
        })
      )
      
      ;; Update validator stats
      (map-set validators
        { validator: tx-sender }
        (merge validator-data {
          total-validations: (+ (get total-validations validator-data) u1),
          last-active: block-height
        })
      )
      
      (ok true)
    )
  )
)

;; Process claim after validation period
(define-public (process-claim (claim-id uint))
  (let (
    (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
    (approve-percentage (if (> (get total-votes claim-data) u0) 
                          (/ (* (get approve-votes claim-data) u10000) (get total-votes claim-data))
                          u0))
    (consensus-reached (>= approve-percentage (var-get consensus-threshold)))
  )
    (asserts! (is-eq (get status claim-data) CLAIM_UNDER_REVIEW) ERR_CLAIM_ALREADY_PROCESSED)
    (asserts! (>= (get total-votes claim-data) (get required-validators claim-data)) ERR_INSUFFICIENT_VALIDATORS)
    
    (if consensus-reached
      ;; Approve claim
      (begin
        (map-set claims
          { claim-id: claim-id }
          (merge claim-data {
            status: CLAIM_APPROVED,
            processed-at: block-height
          })
        )
        
        ;; Update successful validations for approving validators
        (try! (update-validator-reputations claim-id true))
        
        (ok { approved: true, amount: (get amount claim-data) })
      )
      ;; Reject claim
      (begin
        (map-set claims
          { claim-id: claim-id }
          (merge claim-data {
            status: CLAIM_REJECTED,
            processed-at: block-height
          })
        )
        
        ;; Update successful validations for rejecting validators
        (try! (update-validator-reputations claim-id false))
        
        (ok { approved: false, amount: u0 })
      )
    )
  )
)

;; Update validator reputations based on consensus outcome
(define-private (update-validator-reputations (claim-id uint) (claim-approved bool))
  (let (
    (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
  )
    ;; This is a simplified reputation update - in practice would iterate through all validators
    (ok true)
  )
)

;; Expire a claim if validation period has passed
(define-public (expire-claim (claim-id uint))
  (let (
    (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
  )
    (asserts! (>= block-height (get expires-at claim-data)) ERR_UNAUTHORIZED)
    (asserts! (not (or (is-eq (get status claim-data) CLAIM_APPROVED) (is-eq (get status claim-data) CLAIM_REJECTED))) ERR_CLAIM_ALREADY_PROCESSED)
    
    (map-set claims
      { claim-id: claim-id }
      (merge claim-data {
        status: CLAIM_EXPIRED,
        processed-at: block-height
      })
    )
    
    (ok true)
  )
)

;; Increase validator stake
(define-public (increase-stake (additional-amount uint))
  (let (
    (validator-data (unwrap! (map-get? validators { validator: tx-sender }) ERR_VALIDATOR_NOT_FOUND))
  )
    (asserts! (is-eq (get status validator-data) VALIDATOR_ACTIVE) ERR_UNAUTHORIZED)
    
    ;; Transfer additional stake
    (try! (stx-transfer? additional-amount tx-sender (as-contract tx-sender)))
    
    ;; Update validator stake
    (map-set validators
      { validator: tx-sender }
      (merge validator-data {
        stake-amount: (+ (get stake-amount validator-data) additional-amount)
      })
    )
    
    (ok true)
  )
)

;; Withdraw validator stake (only if inactive)
(define-public (withdraw-stake)
  (let (
    (validator-data (unwrap! (map-get? validators { validator: tx-sender }) ERR_VALIDATOR_NOT_FOUND))
    (stake-amount (get stake-amount validator-data))
  )
    (asserts! (is-eq (get status validator-data) VALIDATOR_INACTIVE) ERR_UNAUTHORIZED)
    
    ;; Transfer stake back to validator
    (try! (as-contract (stx-transfer? stake-amount tx-sender tx-sender)))
    
    ;; Remove validator
    (map-delete validators { validator: tx-sender })
    
    (ok stake-amount)
  )
)

;; Read-only functions

;; Get claim information
(define-read-only (get-claim-info (claim-id uint))
  (map-get? claims { claim-id: claim-id })
)

;; Get validator information
(define-read-only (get-validator-info (validator principal))
  (map-get? validators { validator: validator })
)

;; Get claim validation by validator
(define-read-only (get-claim-validation (claim-id uint) (validator principal))
  (map-get? claim-validations { claim-id: claim-id, validator: validator })
)

;; Check if validator is assigned to claim
(define-read-only (is-validator-assigned (claim-id uint) (validator principal))
  (match (map-get? claim-assignments { claim-id: claim-id, validator: validator })
    assignment (get is-active assignment)
    false
  )
)

;; Get current claim count
(define-read-only (get-claim-count)
  (var-get claim-counter)
)

;; Calculate claim consensus percentage
(define-read-only (get-claim-consensus (claim-id uint))
  (match (map-get? claims { claim-id: claim-id })
    claim-data (
      if (> (get total-votes claim-data) u0)
        (some (/ (* (get approve-votes claim-data) u10000) (get total-votes claim-data)))
        (some u0)
    )
    none
  )
)

;; Check if claim has expired
(define-read-only (is-claim-expired (claim-id uint))
  (match (map-get? claims { claim-id: claim-id })
    claim-data (>= block-height (get expires-at claim-data))
    false
  )
)

;; Administrative functions

;; Update minimum validator stake
(define-public (update-min-validator-stake (new-amount uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (var-set min-validator-stake new-amount)
    (ok true)
  )
)

;; Update minimum validators per claim
(define-public (update-min-validators-per-claim (new-amount uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (> new-amount u0) ERR_UNAUTHORIZED)
    (var-set min-validators-per-claim new-amount)
    (ok true)
  )
)

;; Update consensus threshold
(define-public (update-consensus-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (<= new-threshold u10000) ERR_UNAUTHORIZED) ;; Max 100%
    (var-set consensus-threshold new-threshold)
    (ok true)
  )
)

;; Suspend a validator
(define-public (suspend-validator (validator principal))
  (let (
    (validator-data (unwrap! (map-get? validators { validator: validator }) ERR_VALIDATOR_NOT_FOUND))
  )
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    
    (map-set validators
      { validator: validator }
      (merge validator-data { status: VALIDATOR_SUSPENDED })
    )
    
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

;; Get contract settings
(define-read-only (get-contract-settings)
  {
    min-validator-stake: (var-get min-validator-stake),
    min-validators-per-claim: (var-get min-validators-per-claim),
    claim-review-period: (var-get claim-review-period),
    consensus-threshold: (var-get consensus-threshold),
    contract-owner: (var-get contract-owner)
  }
)

