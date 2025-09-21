;; Cooperative Fund Smart Contract
;; Manages pooled funds and profit sharing for farmer cooperatives
;; Enables capital pooling, investment tracking, and transparent profit distribution

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-INSUFFICIENT-FUNDS (err u201))
(define-constant ERR-INVALID-AMOUNT (err u202))
(define-constant ERR-MEMBER-NOT-FOUND (err u203))
(define-constant ERR-ALREADY-MEMBER (err u204))
(define-constant ERR-ZERO-BALANCE (err u205))
(define-constant ERR-DISTRIBUTION-FAILED (err u206))
(define-constant ERR-WITHDRAWAL-LIMIT (err u207))
(define-constant ERR-FUND-LOCKED (err u208))

;; Minimum contribution required to join cooperative
(define-constant MIN-CONTRIBUTION u1000000) ;; 1 STX in micro-STX
(define-constant MAX-WITHDRAWAL-PERCENTAGE u25) ;; 25% max withdrawal per transaction

;; Data Variables
(define-data-var total-fund-balance uint u0)
(define-data-var total-members uint u0)
(define-data-var total-contributions uint u0)
(define-data-var total-profits-distributed uint u0)
(define-data-var fund-locked bool false)
(define-data-var next-distribution-id uint u1)

;; Data Maps
(define-map member-balances
    principal ;; member address
    {
        contributed: uint,
        profits-earned: uint,
        total-balance: uint,
        join-date: uint,
        last-withdrawal: uint,
        withdrawal-count: uint
    }
)

(define-map member-list
    uint ;; member index
    principal ;; member address
)

(define-map member-index
    principal ;; member address
    uint ;; index in member list
)

(define-map contribution-history
    principal ;; member address
    (list 50 {amount: uint, date: uint, transaction-id: uint})
)

(define-map profit-distributions
    uint ;; distribution-id
    {
        total-amount: uint,
        distribution-date: uint,
        members-count: uint,
        distribution-per-share: uint,
        completed: bool
    }
)

(define-map member-profit-claims
    {member: principal, distribution-id: uint}
    {
        amount: uint,
        claimed: bool,
        claim-date: uint
    }
)

(define-map fund-expenses
    uint ;; expense-id
    {
        description: (string-ascii 200),
        amount: uint,
        date: uint,
        approved-by: principal,
        category: (string-ascii 50)
    }
)

(define-data-var next-expense-id uint u1)
(define-data-var next-transaction-id uint u1)

;; Public Functions

;; Join cooperative by contributing funds
(define-public (join-cooperative (contribution uint))
    (let (
        (current-balance (stx-get-balance tx-sender))
        (member-exists (is-some (map-get? member-balances tx-sender)))
        (current-members (var-get total-members))
        (transaction-id (var-get next-transaction-id))
    )
        (asserts! (not member-exists) ERR-ALREADY-MEMBER)
        (asserts! (>= contribution MIN-CONTRIBUTION) ERR-INVALID-AMOUNT)
        (asserts! (>= current-balance contribution) ERR-INSUFFICIENT-FUNDS)
        (asserts! (not (var-get fund-locked)) ERR-FUND-LOCKED)
        
        ;; Transfer funds to contract
        (try! (stx-transfer? contribution tx-sender (as-contract tx-sender)))
        
        ;; Add member to cooperative
        (map-set member-balances tx-sender
            {
                contributed: contribution,
                profits-earned: u0,
                total-balance: contribution,
                join-date: burn-block-height,
                last-withdrawal: u0,
                withdrawal-count: u0
            }
        )
        
        ;; Update member list and index
        (map-set member-list current-members tx-sender)
        (map-set member-index tx-sender current-members)
        
        ;; Initialize contribution history
        (map-set contribution-history tx-sender
            (list {amount: contribution, date: burn-block-height, transaction-id: transaction-id})
        )
        
        ;; Update global counters
        (var-set total-members (+ current-members u1))
        (var-set total-fund-balance (+ (var-get total-fund-balance) contribution))
        (var-set total-contributions (+ (var-get total-contributions) contribution))
        (var-set next-transaction-id (+ transaction-id u1))
        
        (ok true)
    )
)

;; Add funds to existing membership
(define-public (contribute-funds (amount uint))
    (let (
        (current-balance (stx-get-balance tx-sender))
        (member-data (unwrap! (map-get? member-balances tx-sender) ERR-MEMBER-NOT-FOUND))
        (current-history (default-to (list) (map-get? contribution-history tx-sender)))
        (transaction-id (var-get next-transaction-id))
        (new-contribution {amount: amount, date: burn-block-height, transaction-id: transaction-id})
    )
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (>= current-balance amount) ERR-INSUFFICIENT-FUNDS)
        (asserts! (not (var-get fund-locked)) ERR-FUND-LOCKED)
        
        ;; Transfer funds to contract
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        
        ;; Update member balance
        (map-set member-balances tx-sender
            (merge member-data {
                contributed: (+ (get contributed member-data) amount),
                total-balance: (+ (get total-balance member-data) amount)
            })
        )
        
        ;; Update contribution history
        (map-set contribution-history tx-sender
            (unwrap! (as-max-len? (append current-history new-contribution) u50) ERR-INSUFFICIENT-FUNDS)
        )
        
        ;; Update global counters
        (var-set total-fund-balance (+ (var-get total-fund-balance) amount))
        (var-set total-contributions (+ (var-get total-contributions) amount))
        (var-set next-transaction-id (+ transaction-id u1))
        
        (ok true)
    )
)

;; Distribute profits to all members
(define-public (distribute-profits (total-profit uint))
    (let (
        (distribution-id (var-get next-distribution-id))
        (total-members-count (var-get total-members))
        (total-fund (var-get total-fund-balance))
        (profit-per-stx (if (> total-fund u0) (/ (* total-profit u1000000) total-fund) u0))
    )
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (asserts! (> total-profit u0) ERR-INVALID-AMOUNT)
        (asserts! (> total-members-count u0) ERR-MEMBER-NOT-FOUND)
        
        ;; Record distribution event
        (map-set profit-distributions distribution-id
            {
                total-amount: total-profit,
                distribution-date: burn-block-height,
                members-count: total-members-count,
                distribution-per-share: profit-per-stx,
                completed: false
            }
        )
        
        ;; Update distribution counter
        (var-set next-distribution-id (+ distribution-id u1))
        (var-set total-profits-distributed (+ (var-get total-profits-distributed) total-profit))
        
        (ok distribution-id)
    )
)

;; Claim profit share from distribution
(define-public (claim-profit (distribution-id uint))
    (let (
        (member-data (unwrap! (map-get? member-balances tx-sender) ERR-MEMBER-NOT-FOUND))
        (distribution (unwrap! (map-get? profit-distributions distribution-id) ERR-INVALID-AMOUNT))
        (claim-key {member: tx-sender, distribution-id: distribution-id})
        (existing-claim (map-get? member-profit-claims claim-key))
        (member-contribution (get contributed member-data))
        (profit-share (/ (* member-contribution (get distribution-per-share distribution)) u1000000))
    )
        (asserts! (is-none existing-claim) ERR-ALREADY-MEMBER)
        (asserts! (> profit-share u0) ERR-ZERO-BALANCE)
        
        ;; Record profit claim
        (map-set member-profit-claims claim-key
            {
                amount: profit-share,
                claimed: true,
                claim-date: burn-block-height
            }
        )
        
        ;; Update member balance
        (map-set member-balances tx-sender
            (merge member-data {
                profits-earned: (+ (get profits-earned member-data) profit-share),
                total-balance: (+ (get total-balance member-data) profit-share)
            })
        )
        
        (ok profit-share)
    )
)

;; Withdraw funds from cooperative
(define-public (withdraw-funds (amount uint))
    (let (
        (member-data (unwrap! (map-get? member-balances tx-sender) ERR-MEMBER-NOT-FOUND))
        (available-balance (get total-balance member-data))
        (max-withdrawal (/ (* available-balance MAX-WITHDRAWAL-PERCENTAGE) u100))
        (contract-balance (stx-get-balance (as-contract tx-sender)))
    )
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (<= amount available-balance) ERR-INSUFFICIENT-FUNDS)
        (asserts! (<= amount max-withdrawal) ERR-WITHDRAWAL-LIMIT)
        (asserts! (>= contract-balance amount) ERR-INSUFFICIENT-FUNDS)
        (asserts! (not (var-get fund-locked)) ERR-FUND-LOCKED)
        
        ;; Transfer funds to member
        (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
        
        ;; Update member balance
        (map-set member-balances tx-sender
            (merge member-data {
                total-balance: (- available-balance amount),
                last-withdrawal: burn-block-height,
                withdrawal-count: (+ (get withdrawal-count member-data) u1)
            })
        )
        
        ;; Update global fund balance
        (var-set total-fund-balance (- (var-get total-fund-balance) amount))
        
        (ok true)
    )
)

;; Record cooperative expense
(define-public (record-expense
    (description (string-ascii 200))
    (amount uint)
    (category (string-ascii 50))
)
    (let (
        (expense-id (var-get next-expense-id))
        (contract-balance (stx-get-balance (as-contract tx-sender)))
    )
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (>= contract-balance amount) ERR-INSUFFICIENT-FUNDS)
        
        ;; Record expense
        (map-set fund-expenses expense-id
            {
                description: description,
                amount: amount,
                date: burn-block-height,
                approved-by: tx-sender,
                category: category
            }
        )
        
        ;; Update expense counter
        (var-set next-expense-id (+ expense-id u1))
        (var-set total-fund-balance (- (var-get total-fund-balance) amount))
        
        (ok expense-id)
    )
)

;; Lock/unlock fund for maintenance
(define-public (toggle-fund-lock)
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (var-set fund-locked (not (var-get fund-locked)))
        (ok (var-get fund-locked))
    )
)

;; Read-Only Functions

;; Get member balance information
(define-read-only (get-member-balance (member principal))
    (map-get? member-balances member)
)

;; Get member contribution history
(define-read-only (get-contribution-history (member principal))
    (map-get? contribution-history member)
)

;; Get profit distribution details
(define-read-only (get-distribution-details (distribution-id uint))
    (map-get? profit-distributions distribution-id)
)

;; Get member's profit claim status
(define-read-only (get-profit-claim (member principal) (distribution-id uint))
    (map-get? member-profit-claims {member: member, distribution-id: distribution-id})
)

;; Get fund statistics
(define-read-only (get-fund-stats)
    {
        total-balance: (var-get total-fund-balance),
        total-members: (var-get total-members),
        total-contributions: (var-get total-contributions),
        total-profits-distributed: (var-get total-profits-distributed),
        fund-locked: (var-get fund-locked)
    }
)

;; Get expense details
(define-read-only (get-expense (expense-id uint))
    (map-get? fund-expenses expense-id)
)

;; Check if address is a member
(define-read-only (is-member (address principal))
    (is-some (map-get? member-balances address))
)

;; Get member at index
(define-read-only (get-member-at-index (index uint))
    (map-get? member-list index)
)

;; Calculate potential profit share
(define-read-only (calculate-profit-share (member principal) (total-profit uint))
    (match (map-get? member-balances member)
        member-data
        (let (
            (member-contribution (get contributed member-data))
            (total-fund (var-get total-fund-balance))
        )
            (if (> total-fund u0)
                (/ (* member-contribution total-profit) total-fund)
                u0
            )
        )
        u0
    )
)

;; Get contract balance
(define-read-only (get-contract-balance)
    (stx-get-balance (as-contract tx-sender))
)

