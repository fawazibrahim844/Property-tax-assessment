;; title: tax-assessor
;; version: 1.0.0
;; summary: Smart contract for managing property tax assessments
;; description: Manages property valuations, assessment appeals, tax calculations, and exemptions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-value (err u104))
(define-constant err-invalid-status (err u105))
(define-constant err-not-owner (err u106))
(define-constant err-appeal-exists (err u107))
(define-constant err-invalid-amount (err u108))

;; Data Variables
(define-data-var total-properties uint u0)
(define-data-var total-assessments uint u0)
(define-data-var total-appeals uint u0)
(define-data-var administrator principal contract-owner)
(define-data-var base-tax-rate uint u100) ;; 1.00% = 100 basis points

;; Data Maps

;; Property records
(define-map properties
  { property-id: uint }
  {
    address: (string-ascii 100),
    owner: principal,
    property-type: (string-ascii 20),
    square-footage: uint,
    year-built: uint,
    current-assessment: uint,
    last-assessed: uint,
    registered-at: uint
  }
)

;; Assessment history
(define-map assessments
  { assessment-id: uint }
  {
    property-id: uint,
    assessed-value: uint,
    assessor: principal,
    assessment-date: uint,
    notes: (string-ascii 200)
  }
)

;; Appeals tracking
(define-map appeals
  { appeal-id: uint }
  {
    property-id: uint,
    appellant: principal,
    current-assessment: uint,
    proposed-value: uint,
    reason: (string-ascii 300),
    status: (string-ascii 20),
    submitted-at: uint,
    resolved-at: (optional uint),
    resolution: (optional (string-ascii 200))
  }
)

;; Property exemptions
(define-map exemptions
  { property-id: uint, exemption-type: (string-ascii 20) }
  {
    amount: uint,
    granted-by: principal,
    granted-at: uint,
    expires-at: uint,
    active: bool
  }
)

;; Tax records
(define-map tax-records
  { property-id: uint, tax-year: uint }
  {
    assessed-value: uint,
    tax-rate: uint,
    exemptions-total: uint,
    tax-amount: uint,
    paid: bool,
    payment-date: (optional uint)
  }
)

;; Authorized assessors
(define-map authorized-assessors
  { assessor: principal }
  { authorized: bool }
)

;; Property appeal lookup
(define-map property-appeals
  { property-id: uint }
  { appeal-id: (optional uint) }
)

(define-data-var assessment-nonce uint u0)
(define-data-var appeal-nonce uint u0)

;; Public Functions

;; Register a new property
(define-public (register-property (property-id uint) (address (string-ascii 100)) (owner principal) (property-type (string-ascii 20)) (square-footage uint) (year-built uint))
  (begin
    (asserts! (is-authorized-assessor tx-sender) err-unauthorized)
    (asserts! (is-none (map-get? properties { property-id: property-id })) err-already-exists)
    (asserts! (> square-footage u0) err-invalid-value)
    
    (map-set properties
      { property-id: property-id }
      {
        address: address,
        owner: owner,
        property-type: property-type,
        square-footage: square-footage,
        year-built: year-built,
        current-assessment: u0,
        last-assessed: u0,
        registered-at: block-height
      }
    )
    
    (var-set total-properties (+ (var-get total-properties) u1))
    (ok property-id)
  )
)

;; Conduct property assessment
(define-public (assess-property (property-id uint) (assessed-value uint) (notes (string-ascii 200)))
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) err-not-found))
      (assessment-id (var-get assessment-nonce))
    )
    (asserts! (is-authorized-assessor tx-sender) err-unauthorized)
    (asserts! (> assessed-value u0) err-invalid-value)
    
    ;; Record assessment
    (map-set assessments
      { assessment-id: assessment-id }
      {
        property-id: property-id,
        assessed-value: assessed-value,
        assessor: tx-sender,
        assessment-date: block-height,
        notes: notes
      }
    )
    
    ;; Update property record
    (map-set properties
      { property-id: property-id }
      (merge property {
        current-assessment: assessed-value,
        last-assessed: block-height
      })
    )
    
    (var-set assessment-nonce (+ assessment-id u1))
    (var-set total-assessments (+ (var-get total-assessments) u1))
    (ok assessment-id)
  )
)

;; Submit an appeal
(define-public (submit-appeal (property-id uint) (reason (string-ascii 300)) (proposed-value uint))
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) err-not-found))
      (appeal-id (var-get appeal-nonce))
      (existing-appeal (map-get? property-appeals { property-id: property-id }))
    )
    (asserts! (is-eq tx-sender (get owner property)) err-not-owner)
    (asserts! (> (get current-assessment property) u0) err-invalid-value)
    (asserts! (> proposed-value u0) err-invalid-value)
    (asserts! (is-none (get appeal-id existing-appeal)) err-appeal-exists)
    
    ;; Create appeal
    (map-set appeals
      { appeal-id: appeal-id }
      {
        property-id: property-id,
        appellant: tx-sender,
        current-assessment: (get current-assessment property),
        proposed-value: proposed-value,
        reason: reason,
        status: "pending",
        submitted-at: block-height,
        resolved-at: none,
        resolution: none
      }
    )
    
    ;; Link appeal to property
    (map-set property-appeals
      { property-id: property-id }
      { appeal-id: (some appeal-id) }
    )
    
    (var-set appeal-nonce (+ appeal-id u1))
    (var-set total-appeals (+ (var-get total-appeals) u1))
    (ok appeal-id)
  )
)

;; Process an appeal
(define-public (process-appeal (appeal-id uint) (approved bool) (final-value uint) (resolution (string-ascii 200)))
  (let
    (
      (appeal (unwrap! (map-get? appeals { appeal-id: appeal-id }) err-not-found))
      (property (unwrap! (map-get? properties { property-id: (get property-id appeal) }) err-not-found))
    )
    (asserts! (is-authorized-assessor tx-sender) err-unauthorized)
    (asserts! (is-eq (get status appeal) "pending") err-invalid-status)
    (asserts! (> final-value u0) err-invalid-value)
    
    ;; Update appeal
    (map-set appeals
      { appeal-id: appeal-id }
      (merge appeal {
        status: (if approved "approved" "denied"),
        resolved-at: (some block-height),
        resolution: (some resolution)
      })
    )
    
    ;; Update property if approved
    (if approved
      (map-set properties
        { property-id: (get property-id appeal) }
        (merge property {
          current-assessment: final-value,
          last-assessed: block-height
        })
      )
      true
    )
    
    ;; Clear property appeal link
    (map-set property-appeals
      { property-id: (get property-id appeal) }
      { appeal-id: none }
    )
    
    (ok true)
  )
)

;; Apply exemption to property
(define-public (apply-exemption (property-id uint) (exemption-type (string-ascii 20)) (amount uint) (expires-at uint))
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) err-not-found))
    )
    (asserts! (is-authorized-assessor tx-sender) err-unauthorized)
    (asserts! (> amount u0) err-invalid-value)
    
    (map-set exemptions
      { property-id: property-id, exemption-type: exemption-type }
      {
        amount: amount,
        granted-by: tx-sender,
        granted-at: block-height,
        expires-at: expires-at,
        active: true
      }
    )
    
    (ok true)
  )
)

;; Revoke exemption
(define-public (revoke-exemption (property-id uint) (exemption-type (string-ascii 20)))
  (let
    (
      (exemption (unwrap! (map-get? exemptions { property-id: property-id, exemption-type: exemption-type }) err-not-found))
    )
    (asserts! (is-authorized-assessor tx-sender) err-unauthorized)
    
    (map-set exemptions
      { property-id: property-id, exemption-type: exemption-type }
      (merge exemption { active: false })
    )
    
    (ok true)
  )
)

;; Calculate tax for property
(define-public (calculate-tax (property-id uint) (tax-year uint) (tax-rate uint))
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) err-not-found))
      (assessed-value (get current-assessment property))
      (exemptions-total u0) ;; Simplified - would calculate from exemptions map
      (taxable-value (if (> assessed-value exemptions-total) (- assessed-value exemptions-total) u0))
      (tax-amount (/ (* taxable-value tax-rate) u10000))
    )
    (asserts! (> assessed-value u0) err-invalid-value)
    (asserts! (> tax-rate u0) err-invalid-value)
    
    (map-set tax-records
      { property-id: property-id, tax-year: tax-year }
      {
        assessed-value: assessed-value,
        tax-rate: tax-rate,
        exemptions-total: exemptions-total,
        tax-amount: tax-amount,
        paid: false,
        payment-date: none
      }
    )
    
    (ok tax-amount)
  )
)

;; Record tax payment
(define-public (record-payment (property-id uint) (tax-year uint))
  (let
    (
      (tax-record (unwrap! (map-get? tax-records { property-id: property-id, tax-year: tax-year }) err-not-found))
      (property (unwrap! (map-get? properties { property-id: property-id }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender (get owner property)) (is-authorized-assessor tx-sender)) err-unauthorized)
    (asserts! (not (get paid tax-record)) err-invalid-status)
    
    (map-set tax-records
      { property-id: property-id, tax-year: tax-year }
      (merge tax-record {
        paid: true,
        payment-date: (some block-height)
      })
    )
    
    (ok true)
  )
)

;; Transfer property ownership
(define-public (transfer-property (property-id uint) (new-owner principal))
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner property)) err-not-owner)
    
    (map-set properties
      { property-id: property-id }
      (merge property { owner: new-owner })
    )
    
    (ok true)
  )
)

;; Authorize assessor
(define-public (authorize-assessor (assessor principal))
  (begin
    (asserts! (is-eq tx-sender (var-get administrator)) err-owner-only)
    (ok (map-set authorized-assessors
      { assessor: assessor }
      { authorized: true }
    ))
  )
)

;; Revoke assessor authorization
(define-public (revoke-assessor (assessor principal))
  (begin
    (asserts! (is-eq tx-sender (var-get administrator)) err-owner-only)
    (ok (map-set authorized-assessors
      { assessor: assessor }
      { authorized: false }
    ))
  )
)

;; Update base tax rate
(define-public (update-tax-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender (var-get administrator)) err-owner-only)
    (asserts! (> new-rate u0) err-invalid-value)
    (var-set base-tax-rate new-rate)
    (ok new-rate)
  )
)

;; Read-only Functions

;; Get property information
(define-read-only (get-property-info (property-id uint))
  (map-get? properties { property-id: property-id })
)

;; Get assessment details
(define-read-only (get-assessment (assessment-id uint))
  (map-get? assessments { assessment-id: assessment-id })
)

;; Get appeal information
(define-read-only (get-appeal (appeal-id uint))
  (map-get? appeals { appeal-id: appeal-id })
)

;; Get property exemption
(define-read-only (get-exemption (property-id uint) (exemption-type (string-ascii 20)))
  (map-get? exemptions { property-id: property-id, exemption-type: exemption-type })
)

;; Get tax record
(define-read-only (get-tax-record (property-id uint) (tax-year uint))
  (map-get? tax-records { property-id: property-id, tax-year: tax-year })
)

;; Get total properties
(define-read-only (get-total-properties)
  (ok (var-get total-properties))
)

;; Get total assessments
(define-read-only (get-total-assessments)
  (ok (var-get total-assessments))
)

;; Get total appeals
(define-read-only (get-total-appeals)
  (ok (var-get total-appeals))
)

;; Get base tax rate
(define-read-only (get-base-tax-rate)
  (ok (var-get base-tax-rate))
)

;; Check if assessor is authorized
(define-read-only (is-assessor-authorized (assessor principal))
  (default-to false (get authorized (map-get? authorized-assessors { assessor: assessor })))
)

;; Get property pending appeal
(define-read-only (get-property-appeal (property-id uint))
  (map-get? property-appeals { property-id: property-id })
)

;; Private Functions

;; Check if caller is authorized assessor or administrator
(define-private (is-authorized-assessor (caller principal))
  (or
    (is-eq caller (var-get administrator))
    (default-to false (get authorized (map-get? authorized-assessors { assessor: caller })))
  )
)

