;; Crop Registry Smart Contract
;; A comprehensive system for tracking crop yields, ownership, and verification
;; Enables farmers to register, manage, and verify their crop production data

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-CROP-NOT-FOUND (err u101))
(define-constant ERR-INVALID-AMOUNT (err u102))
(define-constant ERR-CROP-ALREADY-EXISTS (err u103))
(define-constant ERR-INVALID-QUALITY (err u104))
(define-constant ERR-CROP-ALREADY-SOLD (err u105))
(define-constant ERR-INSUFFICIENT-BALANCE (err u106))

;; Data Variables
(define-data-var next-crop-id uint u1)
(define-data-var total-registered-crops uint u0)
(define-data-var total-crop-value uint u0)

;; Crop Status Enumeration
(define-constant CROP-STATUS-REGISTERED u1)
(define-constant CROP-STATUS-VERIFIED u2)
(define-constant CROP-STATUS-HARVESTED u3)
(define-constant CROP-STATUS-SOLD u4)

;; Quality Grade Enumeration
(define-constant QUALITY-PREMIUM u1)
(define-constant QUALITY-STANDARD u2)
(define-constant QUALITY-BASIC u3)

;; Data Maps
(define-map crop-records
    uint ;; crop-id
    {
        owner: principal,
        crop-type: (string-ascii 50),
        quantity: uint,
        quality-grade: uint,
        harvest-date: uint,
        registration-date: uint,
        location: (string-ascii 100),
        status: uint,
        estimated-value: uint,
        verified: bool,
        verifier: (optional principal)
    }
)

(define-map farmer-crops
    principal ;; farmer address
    (list 100 uint) ;; list of crop IDs
)

(define-map crop-ownership-history
    uint ;; crop-id
    (list 10 {owner: principal, transfer-date: uint, price: uint})
)

(define-map farmer-stats
    principal ;; farmer address
    {
        total-crops: uint,
        total-quantity: uint,
        total-value: uint,
        verified-crops: uint
    }
)

(define-map quality-standards
    uint ;; quality grade
    {
        name: (string-ascii 20),
        multiplier: uint, ;; value multiplier (e.g., 120 for 20% premium)
        requirements: (string-ascii 200)
    }
)

;; Initialize Quality Standards
(map-set quality-standards QUALITY-PREMIUM
    {
        name: "Premium",
        multiplier: u120,
        requirements: "Highest quality, organic certification, perfect condition"
    }
)

(map-set quality-standards QUALITY-STANDARD
    {
        name: "Standard",
        multiplier: u100,
        requirements: "Good quality, meets industry standards"
    }
)

(map-set quality-standards QUALITY-BASIC
    {
        name: "Basic",
        multiplier: u80,
        requirements: "Acceptable quality, minor imperfections allowed"
    }
)

;; Public Functions

;; Register a new crop yield
(define-public (register-crop
    (crop-type (string-ascii 50))
    (quantity uint)
    (quality-grade uint)
    (location (string-ascii 100))
    (base-value uint)
)
    (let (
        (crop-id (var-get next-crop-id))
        (current-block burn-block-height)
        (farmer-crops-list (default-to (list) (map-get? farmer-crops tx-sender)))
        (quality-info (unwrap! (map-get? quality-standards quality-grade) ERR-INVALID-QUALITY))
        (estimated-value (/ (* base-value (get multiplier quality-info)) u100))
    )
        (asserts! (> quantity u0) ERR-INVALID-AMOUNT)
        (asserts! (<= quality-grade u3) ERR-INVALID-QUALITY)
        (asserts! (> (len crop-type) u0) ERR-INVALID-AMOUNT)
        
        ;; Create crop record
        (map-set crop-records crop-id
            {
                owner: tx-sender,
                crop-type: crop-type,
                quantity: quantity,
                quality-grade: quality-grade,
                harvest-date: current-block,
                registration-date: current-block,
                location: location,
                status: CROP-STATUS-REGISTERED,
                estimated-value: estimated-value,
                verified: false,
                verifier: none
            }
        )
        
        ;; Update farmer's crop list
        (map-set farmer-crops tx-sender
            (unwrap! (as-max-len? (append farmer-crops-list crop-id) u100) ERR-INSUFFICIENT-BALANCE)
        )
        
        ;; Initialize ownership history
        (map-set crop-ownership-history crop-id
            (list {owner: tx-sender, transfer-date: current-block, price: u0})
        )
        
        ;; Update farmer stats
        (let (
            (current-stats (default-to {total-crops: u0, total-quantity: u0, total-value: u0, verified-crops: u0}
                          (map-get? farmer-stats tx-sender)))
        )
            (map-set farmer-stats tx-sender
                {
                    total-crops: (+ (get total-crops current-stats) u1),
                    total-quantity: (+ (get total-quantity current-stats) quantity),
                    total-value: (+ (get total-value current-stats) estimated-value),
                    verified-crops: (get verified-crops current-stats)
                }
            )
        )
        
        ;; Update global counters
        (var-set next-crop-id (+ crop-id u1))
        (var-set total-registered-crops (+ (var-get total-registered-crops) u1))
        (var-set total-crop-value (+ (var-get total-crop-value) estimated-value))
        
        (ok crop-id)
    )
)

;; Verify crop quality and authenticity
(define-public (verify-crop (crop-id uint))
    (let (
        (crop-record (unwrap! (map-get? crop-records crop-id) ERR-CROP-NOT-FOUND))
    )
        (asserts! (not (get verified crop-record)) ERR-CROP-ALREADY-EXISTS)
        
        ;; Update crop record with verification
        (map-set crop-records crop-id
            (merge crop-record {
                verified: true,
                verifier: (some tx-sender),
                status: CROP-STATUS-VERIFIED
            })
        )
        
        ;; Update farmer stats
        (let (
            (farmer (get owner crop-record))
            (current-stats (unwrap! (map-get? farmer-stats farmer) ERR-CROP-NOT-FOUND))
        )
            (map-set farmer-stats farmer
                (merge current-stats {
                    verified-crops: (+ (get verified-crops current-stats) u1)
                })
            )
        )
        
        (ok true)
    )
)

;; Update crop status (harvest, sale, etc.)
(define-public (update-crop-status (crop-id uint) (new-status uint))
    (let (
        (crop-record (unwrap! (map-get? crop-records crop-id) ERR-CROP-NOT-FOUND))
    )
        (asserts! (is-eq tx-sender (get owner crop-record)) ERR-NOT-AUTHORIZED)
        (asserts! (<= new-status u4) ERR-INVALID-AMOUNT)
        (asserts! (not (is-eq (get status crop-record) CROP-STATUS-SOLD)) ERR-CROP-ALREADY-SOLD)
        
        (map-set crop-records crop-id
            (merge crop-record {status: new-status})
        )
        
        (ok true)
    )
)

;; Transfer crop ownership
(define-public (transfer-crop (crop-id uint) (new-owner principal) (price uint))
    (let (
        (crop-record (unwrap! (map-get? crop-records crop-id) ERR-CROP-NOT-FOUND))
        (current-history (default-to (list) (map-get? crop-ownership-history crop-id)))
        (new-history-entry {owner: new-owner, transfer-date: burn-block-height, price: price})
    )
        (asserts! (is-eq tx-sender (get owner crop-record)) ERR-NOT-AUTHORIZED)
        (asserts! (not (is-eq (get status crop-record) CROP-STATUS-SOLD)) ERR-CROP-ALREADY-SOLD)
        
        ;; Update crop ownership
        (map-set crop-records crop-id
            (merge crop-record {
                owner: new-owner,
                status: CROP-STATUS-SOLD
            })
        )
        
        ;; Update ownership history
        (map-set crop-ownership-history crop-id
            (unwrap! (as-max-len? (append current-history new-history-entry) u10) ERR-INSUFFICIENT-BALANCE)
        )
        
        ;; Update new owner's crop list
        (let (
            (new-owner-crops (default-to (list) (map-get? farmer-crops new-owner)))
        )
            (map-set farmer-crops new-owner
                (unwrap! (as-max-len? (append new-owner-crops crop-id) u100) ERR-INSUFFICIENT-BALANCE)
            )
        )
        
        (ok true)
    )
)

;; Read-Only Functions

;; Get detailed crop information
(define-read-only (get-crop-details (crop-id uint))
    (map-get? crop-records crop-id)
)

;; Get farmer's crop list
(define-read-only (get-farmer-crops (farmer principal))
    (map-get? farmer-crops farmer)
)

;; Get farmer statistics
(define-read-only (get-farmer-stats (farmer principal))
    (map-get? farmer-stats farmer)
)

;; Get crop ownership history
(define-read-only (get-ownership-history (crop-id uint))
    (map-get? crop-ownership-history crop-id)
)

;; Get quality standards
(define-read-only (get-quality-standards (quality-grade uint))
    (map-get? quality-standards quality-grade)
)

;; Verify crop ownership
(define-read-only (verify-ownership (crop-id uint) (claimed-owner principal))
    (match (map-get? crop-records crop-id)
        crop-record (is-eq (get owner crop-record) claimed-owner)
        false
    )
)

;; Get total system statistics
(define-read-only (get-system-stats)
    {
        total-crops: (var-get total-registered-crops),
        total-value: (var-get total-crop-value),
        next-id: (var-get next-crop-id)
    }
)

