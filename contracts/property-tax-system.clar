;; TaxLand - Blockchain Real Estate Tax Collection System
;; Automated property tax assessment, collection, and remittance

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_PROPERTY_NOT_FOUND (err u101))
(define-constant ERR_PROPERTY_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_AMOUNT (err u103))
(define-constant ERR_INSUFFICIENT_PAYMENT (err u104))
(define-constant ERR_TRANSFER_FAILED (err u105))
(define-constant ERR_NOT_PROPERTY_OWNER (err u106))
(define-constant ERR_SYSTEM_PAUSED (err u107))
(define-constant ERR_INVALID_TAX_RATE (err u108))
(define-constant ERR_PROPERTY_HAS_LIEN (err u109))
(define-constant ERR_INVALID_PROPERTY_TYPE (err u110))
(define-constant ERR_ASSESSMENT_TOO_LOW (err u111))

;; Property type constants
(define-constant PROPERTY_TYPE_RESIDENTIAL u1)
(define-constant PROPERTY_TYPE_COMMERCIAL u2)
(define-constant PROPERTY_TYPE_INDUSTRIAL u3)
(define-constant PROPERTY_TYPE_AGRICULTURAL u4)

;; Tax calculation constants
(define-constant BASIS_POINTS u10000) ;; 100.00% = 10000 basis points
(define-constant PENALTY_RATE_30_DAYS u150) ;; 1.5% penalty
(define-constant PENALTY_RATE_60_DAYS u300) ;; 3% penalty
(define-constant PENALTY_RATE_90_DAYS u500) ;; 5% penalty
(define-constant MIN_ASSESSED_VALUE u100000) ;; Minimum $1000 in microstacks

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var total-properties-registered uint u0)
(define-data-var total-tax-collected uint u0)
(define-data-var municipal-treasury principal CONTRACT_OWNER)
(define-data-var tax-assessor principal CONTRACT_OWNER)
(define-data-var current-tax-year uint u2024)

;; Data Maps

;; Property registry with comprehensive details
(define-map properties
  { property-id: uint }
  {
    owner: principal,
    property-type: uint,
    assessed-value: uint,
    street-address: (string-ascii 100),
    tax-rate-basis-points: uint,
    registration-block: uint,
    last-assessment-block: uint,
    active: bool
  }
)

;; Tax liability tracking per property per year
(define-map tax-liabilities
  { property-id: uint, tax-year: uint }
  {
    annual-tax-due: uint,
    amount-paid: uint,
    payment-deadline: uint,
    delinquent: bool,
    penalty-amount: uint,
    lien-placed: bool
  }
)

;; Payment history ledger
(define-map payment-records
  { property-id: uint, payment-id: uint }
  {
    payer: principal,
    amount: uint,
    payment-block: uint,
    tax-year: uint,
    receipt-hash: (buff 32)
  }
)

;; Property ownership history
(define-map ownership-transfers
  { property-id: uint, transfer-id: uint }
  {
    previous-owner: principal,
    new-owner: principal,
    transfer-block: uint,
    transfer-price: uint
  }
)

;; Payment counter per property
(define-map property-payment-count
  { property-id: uint }
  { count: uint }
)

;; Transfer counter per property
(define-map property-transfer-count
  { property-id: uint }
  { count: uint }
)

;; Tax rate overrides for specific properties
(define-map property-tax-rate-overrides
  { property-id: uint }
  { override-rate: uint, reason: (string-ascii 50) }
)

;; Administrative access control
(define-map authorized-assessors
  { assessor: principal }
  { authorized: bool, authorization-block: uint }
)

;; Read-only functions

(define-read-only (get-property-details (property-id uint))
  (map-get? properties { property-id: property-id })
)

(define-read-only (get-property-owner (property-id uint))
  (match (map-get? properties { property-id: property-id })
    property-data (ok (get owner property-data))
    ERR_PROPERTY_NOT_FOUND
  )
)

(define-read-only (get-tax-liability (property-id uint) (tax-year uint))
  (map-get? tax-liabilities { property-id: property-id, tax-year: tax-year })
)

(define-read-only (get-payment-record (property-id uint) (payment-id uint))
  (map-get? payment-records { property-id: property-id, payment-id: payment-id })
)

(define-read-only (calculate-annual-tax (assessed-value uint) (tax-rate-bp uint))
  (ok (/ (* assessed-value tax-rate-bp) BASIS_POINTS))
)

(define-read-only (calculate-penalty (principal-amount uint) (days-overdue uint))
  (let
    (
      (penalty-rate (if (>= days-overdue u90)
                       PENALTY_RATE_90_DAYS
                       (if (>= days-overdue u60)
                           PENALTY_RATE_60_DAYS
                           (if (>= days-overdue u30)
                               PENALTY_RATE_30_DAYS
                               u0))))
    )
    (ok (/ (* principal-amount penalty-rate) BASIS_POINTS))
  )
)

(define-read-only (get-outstanding-balance (property-id uint) (tax-year uint))
  (match (map-get? tax-liabilities { property-id: property-id, tax-year: tax-year })
    liability
    (let
      (
        (total-due (+ (get annual-tax-due liability) (get penalty-amount liability)))
        (paid (get amount-paid liability))
      )
      (ok (if (> total-due paid) (- total-due paid) u0))
    )
    ERR_PROPERTY_NOT_FOUND
  )
)

(define-read-only (is-property-delinquent (property-id uint) (tax-year uint))
  (match (map-get? tax-liabilities { property-id: property-id, tax-year: tax-year })
    liability (ok (get delinquent liability))
    ERR_PROPERTY_NOT_FOUND
  )
)

(define-read-only (get-total-properties)
  (ok (var-get total-properties-registered))
)

(define-read-only (get-total-tax-collected)
  (ok (var-get total-tax-collected))
)

(define-read-only (get-municipal-treasury)
  (ok (var-get municipal-treasury))
)

(define-read-only (is-contract-paused)
  (ok (var-get contract-paused))
)

(define-read-only (is-authorized-assessor (assessor principal))
  (match (map-get? authorized-assessors { assessor: assessor })
    auth-data (ok (get authorized auth-data))
    (ok false)
  )
)

;; Private functions

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT_OWNER)
)

(define-private (is-valid-property-type (property-type uint))
  (or
    (is-eq property-type PROPERTY_TYPE_RESIDENTIAL)
    (or
      (is-eq property-type PROPERTY_TYPE_COMMERCIAL)
      (or
        (is-eq property-type PROPERTY_TYPE_INDUSTRIAL)
        (is-eq property-type PROPERTY_TYPE_AGRICULTURAL)
      )
    )
  )
)

(define-private (check-assessor-authorization)
  (or
    (is-contract-owner)
    (match (map-get? authorized-assessors { assessor: tx-sender })
      auth-data (get authorized auth-data)
      false
    )
  )
)

;; Public functions

;; Register a new property in the system
(define-public (register-property 
    (property-id uint)
    (property-type uint)
    (assessed-value uint)
    (street-address (string-ascii 100))
    (tax-rate-bp uint)
  )
  (let
    (
      (existing-property (map-get? properties { property-id: property-id }))
    )
    (asserts! (not (var-get contract-paused)) ERR_SYSTEM_PAUSED)
    (asserts! (is-none existing-property) ERR_PROPERTY_ALREADY_EXISTS)
    (asserts! (is-valid-property-type property-type) ERR_INVALID_PROPERTY_TYPE)
    (asserts! (>= assessed-value MIN_ASSESSED_VALUE) ERR_ASSESSMENT_TOO_LOW)
    (asserts! (<= tax-rate-bp BASIS_POINTS) ERR_INVALID_TAX_RATE)
    
    (map-set properties
      { property-id: property-id }
      {
        owner: tx-sender,
        property-type: property-type,
        assessed-value: assessed-value,
        street-address: street-address,
        tax-rate-basis-points: tax-rate-bp,
        registration-block: stacks-block-height,
        last-assessment-block: stacks-block-height,
        active: true
      }
    )
    
    (var-set total-properties-registered (+ (var-get total-properties-registered) u1))
    (ok property-id)
  )
)

;; Update property assessment value
(define-public (update-property-assessment (property-id uint) (new-assessed-value uint))
  (let
    (
      (property-data (unwrap! (map-get? properties { property-id: property-id }) ERR_PROPERTY_NOT_FOUND))
    )
    (asserts! (not (var-get contract-paused)) ERR_SYSTEM_PAUSED)
    (asserts! (check-assessor-authorization) ERR_UNAUTHORIZED)
    (asserts! (>= new-assessed-value MIN_ASSESSED_VALUE) ERR_ASSESSMENT_TOO_LOW)
    
    (map-set properties
      { property-id: property-id }
      (merge property-data {
        assessed-value: new-assessed-value,
        last-assessment-block: stacks-block-height
      })
    )
    (ok true)
  )
)

;; Generate annual tax liability for a property
(define-public (assess-annual-tax (property-id uint) (tax-year uint))
  (let
    (
      (property-data (unwrap! (map-get? properties { property-id: property-id }) ERR_PROPERTY_NOT_FOUND))
      (assessed-value (get assessed-value property-data))
      (tax-rate (get tax-rate-basis-points property-data))
      (annual-tax (unwrap! (calculate-annual-tax assessed-value tax-rate) ERR_INVALID_AMOUNT))
      (payment-deadline (+ stacks-block-height u52560)) ;; Approximately 1 year in blocks
    )
    (asserts! (not (var-get contract-paused)) ERR_SYSTEM_PAUSED)
    (asserts! (check-assessor-authorization) ERR_UNAUTHORIZED)
    (asserts! (get active property-data) ERR_PROPERTY_NOT_FOUND)
    
    (map-set tax-liabilities
      { property-id: property-id, tax-year: tax-year }
      {
        annual-tax-due: annual-tax,
        amount-paid: u0,
        payment-deadline: payment-deadline,
        delinquent: false,
        penalty-amount: u0,
        lien-placed: false
      }
    )
    (ok annual-tax)
  )
)

;; Process tax payment
(define-public (pay-property-tax (property-id uint) (tax-year uint) (payment-amount uint))
  (let
    (
      (property-data (unwrap! (map-get? properties { property-id: property-id }) ERR_PROPERTY_NOT_FOUND))
      (liability (unwrap! (map-get? tax-liabilities { property-id: property-id, tax-year: tax-year }) ERR_PROPERTY_NOT_FOUND))
      (current-paid (get amount-paid liability))
      (total-due (+ (get annual-tax-due liability) (get penalty-amount liability)))
      (remaining-balance (if (> total-due current-paid) (- total-due current-paid) u0))
      (treasury (var-get municipal-treasury))
      (payment-count (default-to { count: u0 } (map-get? property-payment-count { property-id: property-id })))
      (new-count (+ (get count payment-count) u1))
      (receipt-hash (sha256 (concat (concat (unwrap-panic (to-consensus-buff? property-id)) (unwrap-panic (to-consensus-buff? payment-amount))) (unwrap-panic (to-consensus-buff? stacks-block-height)))))
    )
    (asserts! (not (var-get contract-paused)) ERR_SYSTEM_PAUSED)
    (asserts! (is-eq tx-sender (get owner property-data)) ERR_NOT_PROPERTY_OWNER)
    (asserts! (> payment-amount u0) ERR_INVALID_AMOUNT)
    (asserts! (<= payment-amount remaining-balance) ERR_INVALID_AMOUNT)
    
    ;; Transfer payment to municipal treasury
    (unwrap! (stx-transfer? payment-amount tx-sender treasury) ERR_TRANSFER_FAILED)
    
    ;; Update liability record
    (map-set tax-liabilities
      { property-id: property-id, tax-year: tax-year }
      (merge liability { amount-paid: (+ current-paid payment-amount) })
    )
    
    ;; Record payment
    (map-set payment-records
      { property-id: property-id, payment-id: new-count }
      {
        payer: tx-sender,
        amount: payment-amount,
        payment-block: stacks-block-height,
        tax-year: tax-year,
        receipt-hash: receipt-hash
      }
    )
    
    (map-set property-payment-count
      { property-id: property-id }
      { count: new-count }
    )
    
    (var-set total-tax-collected (+ (var-get total-tax-collected) payment-amount))
    (ok receipt-hash)
  )
)

;; Transfer property ownership
(define-public (transfer-property (property-id uint) (new-owner principal) (sale-price uint))
  (let
    (
      (property-data (unwrap! (map-get? properties { property-id: property-id }) ERR_PROPERTY_NOT_FOUND))
      (current-year (var-get current-tax-year))
      (liability (map-get? tax-liabilities { property-id: property-id, tax-year: current-year }))
      (transfer-count (default-to { count: u0 } (map-get? property-transfer-count { property-id: property-id })))
      (new-count (+ (get count transfer-count) u1))
    )
    (asserts! (not (var-get contract-paused)) ERR_SYSTEM_PAUSED)
    (asserts! (is-eq tx-sender (get owner property-data)) ERR_NOT_PROPERTY_OWNER)
    
    ;; Check for liens
    (match liability
      existing-liability (asserts! (not (get lien-placed existing-liability)) ERR_PROPERTY_HAS_LIEN)
      true
    )
    
    ;; Record transfer
    (map-set ownership-transfers
      { property-id: property-id, transfer-id: new-count }
      {
        previous-owner: tx-sender,
        new-owner: new-owner,
        transfer-block: stacks-block-height,
        transfer-price: sale-price
      }
    )
    
    (map-set property-transfer-count
      { property-id: property-id }
      { count: new-count }
    )
    
    ;; Update ownership
    (map-set properties
      { property-id: property-id }
      (merge property-data { owner: new-owner })
    )
    
    (ok true)
  )
)

;; Mark property as delinquent and apply penalties
(define-public (mark-delinquent (property-id uint) (tax-year uint) (days-overdue uint))
  (let
    (
      (liability (unwrap! (map-get? tax-liabilities { property-id: property-id, tax-year: tax-year }) ERR_PROPERTY_NOT_FOUND))
      (principal-amount (get annual-tax-due liability))
      (penalty (unwrap! (calculate-penalty principal-amount days-overdue) ERR_INVALID_AMOUNT))
    )
    (asserts! (not (var-get contract-paused)) ERR_SYSTEM_PAUSED)
    (asserts! (check-assessor-authorization) ERR_UNAUTHORIZED)
    (asserts! (> stacks-block-height (get payment-deadline liability)) ERR_UNAUTHORIZED)
    
    (map-set tax-liabilities
      { property-id: property-id, tax-year: tax-year }
      (merge liability {
        delinquent: true,
        penalty-amount: penalty
      })
    )
    (ok penalty)
  )
)

;; Place lien on delinquent property
(define-public (place-lien (property-id uint) (tax-year uint))
  (let
    (
      (liability (unwrap! (map-get? tax-liabilities { property-id: property-id, tax-year: tax-year }) ERR_PROPERTY_NOT_FOUND))
    )
    (asserts! (not (var-get contract-paused)) ERR_SYSTEM_PAUSED)
    (asserts! (check-assessor-authorization) ERR_UNAUTHORIZED)
    (asserts! (get delinquent liability) ERR_UNAUTHORIZED)
    
    (map-set tax-liabilities
      { property-id: property-id, tax-year: tax-year }
      (merge liability { lien-placed: true })
    )
    (ok true)
  )
)

;; Administrative functions

(define-public (set-municipal-treasury (new-treasury principal))
  (begin
    (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
    (var-set municipal-treasury new-treasury)
    (ok true)
  )
)

(define-public (authorize-assessor (assessor principal))
  (begin
    (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
    (map-set authorized-assessors
      { assessor: assessor }
      { authorized: true, authorization-block: stacks-block-height }
    )
    (ok true)
  )
)

(define-public (revoke-assessor (assessor principal))
  (begin
    (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
    (map-set authorized-assessors
      { assessor: assessor }
      { authorized: false, authorization-block: stacks-block-height }
    )
    (ok true)
  )
)

(define-public (pause-contract)
  (begin
    (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
    (var-set contract-paused true)
    (ok true)
  )
)

(define-public (resume-contract)
  (begin
    (asserts! (is-contract-owner) ERR_UNAUTHORIZED)
    (var-set contract-paused false)
    (ok true)
  )
)

(define-public (set-current-tax-year (year uint))
  (begin
    (asserts! (check-assessor-authorization) ERR_UNAUTHORIZED)
    (var-set current-tax-year year)
    (ok true)
  )
)

;; title: property-tax-system
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

