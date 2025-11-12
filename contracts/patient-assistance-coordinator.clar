;; title: patient-assistance-coordinator
;; version: 1.0.0
;; summary: Patient assistance program coordinator for specialty drug financial support
;; description: Manages patient assistance applications, program eligibility, approvals, and cost reduction tracking

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-invalid-amount (err u105))

;; Application status constants
(define-constant status-pending u1)
(define-constant status-under-review u2)
(define-constant status-approved u3)
(define-constant status-denied u4)
(define-constant status-active u5)
(define-constant status-expired u6)

;; Program type constants
(define-constant program-manufacturer u1)
(define-constant program-foundation u2)
(define-constant program-copay u3)

;; Data Variables
(define-data-var next-patient-id uint u1)
(define-data-var next-program-id uint u1)
(define-data-var next-application-id uint u1)
(define-data-var total-patients uint u0)
(define-data-var total-programs uint u0)
(define-data-var total-applications uint u0)
(define-data-var total-cost-savings uint u0)

;; Data Maps

;; Patient assistance profiles
(define-map patients
  { patient-id: uint }
  {
    patient-address: principal,
    medication-name: (string-ascii 100),
    monthly-cost: uint,
    insurance-status: (string-ascii 50),
    registered-at: uint,
    active: bool
  }
)

;; Assistance programs
(define-map programs
  { program-id: uint }
  {
    program-name: (string-ascii 100),
    program-type: uint,
    max-funding: uint,
    income-limit: uint,
    medication-category: (string-ascii 50),
    active: bool,
    created-at: uint,
    created-by: principal
  }
)

;; Applications
(define-map applications
  { application-id: uint }
  {
    patient-id: uint,
    program-id: uint,
    applied-at: uint,
    status: uint,
    requested-amount: uint,
    approved-amount: uint,
    reviewed-by: (optional principal),
    reviewed-at: (optional uint),
    notes: (string-ascii 200)
  }
)

;; Approvals tracking
(define-map approvals
  { application-id: uint }
  {
    approved-at: uint,
    approved-by: principal,
    funding-source: uint,
    funding-amount: uint,
    start-date: uint,
    end-date: uint,
    renewal-required: bool
  }
)

;; Cost reduction tracking
(define-map savings
  { patient-id: uint, tracking-id: uint }
  {
    original-cost: uint,
    reduced-cost: uint,
    savings-amount: uint,
    recorded-at: uint,
    application-id: uint
  }
)

;; Patient application index
(define-map patient-applications
  { patient-id: uint, index: uint }
  { application-id: uint }
)

(define-map patient-application-count
  { patient-id: uint }
  { count: uint }
)

;; Authorization map for reviewers
(define-map authorized-reviewers
  { reviewer: principal }
  { authorized: bool }
)

;; Public Functions

;; Register a new patient for assistance
(define-public (register-patient
  (medication-name (string-ascii 100))
  (monthly-cost uint)
  (insurance-status (string-ascii 50)))
  (let
    (
      (patient-id (var-get next-patient-id))
    )
    (asserts! (> monthly-cost u0) err-invalid-amount)
    (map-set patients
      { patient-id: patient-id }
      {
        patient-address: tx-sender,
        medication-name: medication-name,
        monthly-cost: monthly-cost,
        insurance-status: insurance-status,
        registered-at: stacks-block-height,
        active: true
      }
    )
    (var-set next-patient-id (+ patient-id u1))
    (var-set total-patients (+ (var-get total-patients) u1))
    (map-set patient-application-count
      { patient-id: patient-id }
      { count: u0 }
    )
    (ok patient-id)
  )
)

;; Create a new assistance program (admin only)
(define-public (create-program
  (program-name (string-ascii 100))
  (program-type uint)
  (max-funding uint)
  (income-limit uint)
  (medication-category (string-ascii 50)))
  (let
    (
      (program-id (var-get next-program-id))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> max-funding u0) err-invalid-amount)
    (map-set programs
      { program-id: program-id }
      {
        program-name: program-name,
        program-type: program-type,
        max-funding: max-funding,
        income-limit: income-limit,
        medication-category: medication-category,
        active: true,
        created-at: stacks-block-height,
        created-by: tx-sender
      }
    )
    (var-set next-program-id (+ program-id u1))
    (var-set total-programs (+ (var-get total-programs) u1))
    (ok program-id)
  )
)

;; Submit an application
(define-public (submit-application
  (patient-id uint)
  (program-id uint)
  (requested-amount uint)
  (notes (string-ascii 200)))
  (let
    (
      (application-id (var-get next-application-id))
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
      (program (unwrap! (map-get? programs { program-id: program-id }) err-not-found))
      (app-count-data (unwrap! (map-get? patient-application-count { patient-id: patient-id }) err-not-found))
      (current-count (get count app-count-data))
    )
    (asserts! (is-eq (get patient-address patient) tx-sender) err-unauthorized)
    (asserts! (get active patient) err-invalid-status)
    (asserts! (get active program) err-invalid-status)
    (asserts! (> requested-amount u0) err-invalid-amount)
    (map-set applications
      { application-id: application-id }
      {
        patient-id: patient-id,
        program-id: program-id,
        applied-at: stacks-block-height,
        status: status-pending,
        requested-amount: requested-amount,
        approved-amount: u0,
        reviewed-by: none,
        reviewed-at: none,
        notes: notes
      }
    )
    (map-set patient-applications
      { patient-id: patient-id, index: current-count }
      { application-id: application-id }
    )
    (map-set patient-application-count
      { patient-id: patient-id }
      { count: (+ current-count u1) }
    )
    (var-set next-application-id (+ application-id u1))
    (var-set total-applications (+ (var-get total-applications) u1))
    (ok application-id)
  )
)

;; Update application status (authorized reviewers)
(define-public (update-application-status
  (application-id uint)
  (new-status uint)
  (approved-amount uint))
  (let
    (
      (application (unwrap! (map-get? applications { application-id: application-id }) err-not-found))
      (is-authorized (default-to false (get authorized (map-get? authorized-reviewers { reviewer: tx-sender }))))
    )
    (asserts! (or (is-eq tx-sender contract-owner) is-authorized) err-unauthorized)
    (asserts! (<= new-status status-expired) err-invalid-status)
    (map-set applications
      { application-id: application-id }
      (merge application {
        status: new-status,
        approved-amount: approved-amount,
        reviewed-by: (some tx-sender),
        reviewed-at: (some stacks-block-height)
      })
    )
    (ok true)
  )
)

;; Record approval with funding details
(define-public (record-approval
  (application-id uint)
  (funding-source uint)
  (funding-amount uint)
  (duration-blocks uint))
  (let
    (
      (application (unwrap! (map-get? applications { application-id: application-id }) err-not-found))
      (is-authorized (default-to false (get authorized (map-get? authorized-reviewers { reviewer: tx-sender }))))
    )
    (asserts! (or (is-eq tx-sender contract-owner) is-authorized) err-unauthorized)
    (asserts! (is-eq (get status application) status-approved) err-invalid-status)
    (asserts! (> funding-amount u0) err-invalid-amount)
    (map-set approvals
      { application-id: application-id }
      {
        approved-at: stacks-block-height,
        approved-by: tx-sender,
        funding-source: funding-source,
        funding-amount: funding-amount,
        start-date: stacks-block-height,
        end-date: (+ stacks-block-height duration-blocks),
        renewal-required: true
      }
    )
    (ok true)
  )
)

;; Record cost savings
(define-public (record-savings
  (patient-id uint)
  (tracking-id uint)
  (original-cost uint)
  (reduced-cost uint)
  (application-id uint))
  (let
    (
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
      (savings-amount (- original-cost reduced-cost))
    )
    (asserts! (is-eq (get patient-address patient) tx-sender) err-unauthorized)
    (asserts! (> original-cost reduced-cost) err-invalid-amount)
    (map-set savings
      { patient-id: patient-id, tracking-id: tracking-id }
      {
        original-cost: original-cost,
        reduced-cost: reduced-cost,
        savings-amount: savings-amount,
        recorded-at: stacks-block-height,
        application-id: application-id
      }
    )
    (var-set total-cost-savings (+ (var-get total-cost-savings) savings-amount))
    (ok savings-amount)
  )
)

;; Authorize reviewer
(define-public (authorize-reviewer (reviewer principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-reviewers
      { reviewer: reviewer }
      { authorized: true }
    )
    (ok true)
  )
)

;; Revoke reviewer authorization
(define-public (revoke-reviewer (reviewer principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-reviewers
      { reviewer: reviewer }
      { authorized: false }
    )
    (ok true)
  )
)

;; Read-Only Functions

;; Get patient information
(define-read-only (get-patient (patient-id uint))
  (map-get? patients { patient-id: patient-id })
)

;; Get program information
(define-read-only (get-program (program-id uint))
  (map-get? programs { program-id: program-id })
)

;; Get application information
(define-read-only (get-application (application-id uint))
  (map-get? applications { application-id: application-id })
)

;; Get approval information
(define-read-only (get-approval (application-id uint))
  (map-get? approvals { application-id: application-id })
)

;; Get savings information
(define-read-only (get-savings (patient-id uint) (tracking-id uint))
  (map-get? savings { patient-id: patient-id, tracking-id: tracking-id })
)

;; Get patient application by index
(define-read-only (get-patient-application (patient-id uint) (index uint))
  (map-get? patient-applications { patient-id: patient-id, index: index })
)

;; Get patient application count
(define-read-only (get-patient-application-count (patient-id uint))
  (map-get? patient-application-count { patient-id: patient-id })
)

;; Check if reviewer is authorized
(define-read-only (is-authorized-reviewer (reviewer principal))
  (default-to false (get authorized (map-get? authorized-reviewers { reviewer: reviewer })))
)

;; Get total statistics
(define-read-only (get-statistics)
  {
    total-patients: (var-get total-patients),
    total-programs: (var-get total-programs),
    total-applications: (var-get total-applications),
    total-cost-savings: (var-get total-cost-savings)
  }
)

;; Get contract owner
(define-read-only (get-contract-owner)
  contract-owner
)

