;; VR Property Lease Smart Contract
;; Tokenize and lease virtual reality properties with crypto-backed rental agreements

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-property-occupied (err u105))
(define-constant err-lease-not-active (err u106))
(define-constant err-insufficient-payment (err u107))
(define-constant err-invalid-duration (err u108))
(define-constant err-property-not-available (err u109))
(define-constant err-lease-expired (err u110))
(define-constant err-early-termination (err u111))
(define-constant err-no-balance (err u112))
(define-constant err-payment-overdue (err u113))

(define-constant min-lease-duration u30) ;; 30 days minimum
(define-constant max-lease-duration u365) ;; 365 days maximum
(define-constant grace-period u7) ;; 7 days grace period
(define-constant late-fee-percentage u5) ;; 5% late fee
(define-constant platform-fee-percentage u2) ;; 2% platform fee

;; Data Variables
(define-data-var property-counter uint u0)
(define-data-var lease-counter uint u0)
(define-data-var platform-earnings uint u0)

;; Data Maps
(define-map properties
  { property-id: uint }
  {
    owner: principal,
    name: (string-ascii 100),
    location: (string-ascii 200),
    description: (string-ascii 500),
    monthly-rate: uint,
    deposit-amount: uint,
    max-occupancy: uint,
    is-available: bool,
    created-at: uint,
    total-earnings: uint
  }
)

(define-map leases
  { lease-id: uint }
  {
    property-id: uint,
    tenant: principal,
    start-block: uint,
    end-block: uint,
    monthly-rate: uint,
    deposit-paid: uint,
    last-payment-block: uint,
    is-active: bool,
    total-paid: uint,
    late-fees: uint
  }
)

(define-map property-leases
  { property-id: uint }
  { current-lease-id: uint }
)

(define-map owner-balances
  { owner: principal }
  { balance: uint }
)

(define-map tenant-leases
  { tenant: principal }
  { lease-ids: (list 50 uint) }
)

(define-map owner-properties
  { owner: principal }
  { property-ids: (list 50 uint) }
)

(define-map payment-history
  { lease-id: uint, payment-number: uint }
  {
    amount: uint,
    block-height: uint,
    late-fee: uint
  }
)

;; Private Functions
(define-private (calculate-platform-fee (amount uint))
  (/ (* amount platform-fee-percentage) u100)
)

(define-private (calculate-late-fee (amount uint))
  (/ (* amount late-fee-percentage) u100)
)

(define-private (blocks-to-days (blocks uint))
  (/ blocks u144) ;; Approximate blocks per day
)

(define-private (days-to-blocks (days uint))
  (* days u144)
)

;; Read-Only Functions
(define-read-only (get-property (property-id uint))
  (map-get? properties { property-id: property-id })
)

(define-read-only (get-lease (lease-id uint))
  (map-get? leases { lease-id: lease-id })
)

(define-read-only (get-property-lease (property-id uint))
  (map-get? property-leases { property-id: property-id })
)

(define-read-only (get-owner-balance (owner principal))
  (default-to { balance: u0 }
    (map-get? owner-balances { owner: owner })
  )
)

(define-read-only (get-platform-earnings)
  (ok (var-get platform-earnings))
)

(define-read-only (get-property-counter)
  (ok (var-get property-counter))
)

(define-read-only (get-lease-counter)
  (ok (var-get lease-counter))
)

(define-read-only (is-lease-active (lease-id uint))
  (match (map-get? leases { lease-id: lease-id })
    lease (ok (get is-active lease))
    (err err-not-found)
  )
)

(define-read-only (get-tenant-leases (tenant principal))
  (default-to { lease-ids: (list) }
    (map-get? tenant-leases { tenant: tenant })
  )
)

(define-read-only (get-owner-properties (owner principal))
  (default-to { property-ids: (list) }
    (map-get? owner-properties { owner: owner })
  )
)

(define-read-only (get-payment-record (lease-id uint) (payment-number uint))
  (map-get? payment-history { lease-id: lease-id, payment-number: payment-number })
)

(define-read-only (calculate-outstanding-rent (lease-id uint) (current-block uint))
  (match (map-get? leases { lease-id: lease-id })
    lease
    (let
      (
        (blocks-since-payment (- current-block (get last-payment-block lease)))
        (months-due (/ (blocks-to-days blocks-since-payment) u30))
        (base-rent (* months-due (get monthly-rate lease)))
        (is-late (> blocks-since-payment (days-to-blocks grace-period)))
        (late-fee (if is-late (calculate-late-fee base-rent) u0))
      )
      (ok { base-rent: base-rent, late-fee: late-fee, total-due: (+ base-rent late-fee) })
    )
    (err err-not-found)
  )
)

;; Public Functions
(define-public (register-property
  (name (string-ascii 100))
  (location (string-ascii 200))
  (description (string-ascii 500))
  (monthly-rate uint)
  (deposit-amount uint)
  (max-occupancy uint)
)
  (let
    (
      (property-id (+ (var-get property-counter) u1))
      (owner-props (get property-ids (get-owner-properties tx-sender)))
    )
    (asserts! (> monthly-rate u0) (err err-invalid-amount))
    (asserts! (> deposit-amount u0) (err err-invalid-amount))
    (asserts! (> max-occupancy u0) (err err-invalid-amount))
    
    (map-set properties
      { property-id: property-id }
      {
        owner: tx-sender,
        name: name,
        location: location,
        description: description,
        monthly-rate: monthly-rate,
        deposit-amount: deposit-amount,
        max-occupancy: max-occupancy,
        is-available: true,
        created-at: stacks-block-height,
        total-earnings: u0
      }
    )
    
    (map-set owner-properties
      { owner: tx-sender }
      { property-ids: (unwrap-panic (as-max-len? (append owner-props property-id) u50)) }
    )
    
    (var-set property-counter property-id)
    (ok property-id)
  )
)

(define-public (update-property-availability (property-id uint) (is-available bool))
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) (err err-not-found)))
    )
    (asserts! (is-eq tx-sender (get owner property)) (err err-unauthorized))
    
    (map-set properties
      { property-id: property-id }
      (merge property { is-available: is-available })
    )
    (ok true)
  )
)

(define-public (initiate-lease (property-id uint) (duration-days uint))
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) (err err-not-found)))
      (lease-id (+ (var-get lease-counter) u1))
      (deposit (get deposit-amount property))
      (monthly-rate (get monthly-rate property))
      (total-upfront (+ deposit monthly-rate))
      (duration-blocks (days-to-blocks duration-days))
      (tenant-lease-list (get lease-ids (get-tenant-leases tx-sender)))
      (platform-fee (calculate-platform-fee monthly-rate))
      (owner-payment (- monthly-rate platform-fee))
    )
    (asserts! (get is-available property) (err err-property-not-available))
    (asserts! (is-none (map-get? property-leases { property-id: property-id })) (err err-property-occupied))
    (asserts! (>= duration-days min-lease-duration) (err err-invalid-duration))
    (asserts! (<= duration-days max-lease-duration) (err err-invalid-duration))
    
    (unwrap! (stx-transfer? total-upfront tx-sender (as-contract tx-sender)) (err err-insufficient-payment))
    
    (map-set leases
      { lease-id: lease-id }
      {
        property-id: property-id,
        tenant: tx-sender,
        start-block: stacks-block-height,
        end-block: (+ stacks-block-height duration-blocks),
        monthly-rate: monthly-rate,
        deposit-paid: deposit,
        last-payment-block: stacks-block-height,
        is-active: true,
        total-paid: monthly-rate,
        late-fees: u0
      }
    )
    
    (map-set property-leases
      { property-id: property-id }
      { current-lease-id: lease-id }
    )
    
    (map-set payment-history
      { lease-id: lease-id, payment-number: u1 }
      {
        amount: monthly-rate,
        block-height: stacks-block-height,
        late-fee: u0
      }
    )
    
    (map-set tenant-leases
      { tenant: tx-sender }
      { lease-ids: (unwrap-panic (as-max-len? (append tenant-lease-list lease-id) u50)) }
    )
    
    (map-set owner-balances
      { owner: (get owner property) }
      { balance: (+ (get balance (get-owner-balance (get owner property))) owner-payment) }
    )
    
    (var-set platform-earnings (+ (var-get platform-earnings) platform-fee))
    (var-set lease-counter lease-id)
    (ok lease-id)
  )
)

(define-public (pay-rent (lease-id uint))
  (let
    (
      (lease (unwrap! (map-get? leases { lease-id: lease-id }) (err err-not-found)))
      (property (unwrap! (map-get? properties { property-id: (get property-id lease) }) (err err-not-found)))
      (blocks-since-payment (- stacks-block-height (get last-payment-block lease)))
      (is-late (> blocks-since-payment (days-to-blocks (+ u30 grace-period))))
      (monthly-rate (get monthly-rate lease))
      (late-fee (if is-late (calculate-late-fee monthly-rate) u0))
      (total-payment (+ monthly-rate late-fee))
      (platform-fee (calculate-platform-fee monthly-rate))
      (owner-payment (- monthly-rate platform-fee))
      (payment-count (/ (blocks-to-days (- stacks-block-height (get start-block lease))) u30))
    )
    (asserts! (is-eq tx-sender (get tenant lease)) (err err-unauthorized))
    (asserts! (get is-active lease) (err err-lease-not-active))
    (asserts! (<= stacks-block-height (get end-block lease)) (err err-lease-expired))
    
    (unwrap! (stx-transfer? total-payment tx-sender (as-contract tx-sender)) (err err-insufficient-payment))
    
    (map-set leases
      { lease-id: lease-id }
      (merge lease {
        last-payment-block: stacks-block-height,
        total-paid: (+ (get total-paid lease) total-payment),
        late-fees: (+ (get late-fees lease) late-fee)
      })
    )
    
    (map-set payment-history
      { lease-id: lease-id, payment-number: (+ payment-count u1) }
      {
        amount: monthly-rate,
        block-height: stacks-block-height,
        late-fee: late-fee
      }
    )
    
    (map-set owner-balances
      { owner: (get owner property) }
      { balance: (+ (get balance (get-owner-balance (get owner property))) owner-payment) }
    )
    
    (map-set properties
      { property-id: (get property-id lease) }
      (merge property { total-earnings: (+ (get total-earnings property) owner-payment) })
    )
    
    (var-set platform-earnings (+ (var-get platform-earnings) (+ platform-fee late-fee)))
    (ok true)
  )
)

(define-public (terminate-lease (lease-id uint))
  (let
    (
      (lease (unwrap! (map-get? leases { lease-id: lease-id }) (err err-not-found)))
      (property (unwrap! (map-get? properties { property-id: (get property-id lease) }) (err err-not-found)))
      (is-owner (is-eq tx-sender (get owner property)))
      (is-tenant (is-eq tx-sender (get tenant lease)))
      (lease-completed (>= stacks-block-height (get end-block lease)))
      (deposit (get deposit-paid lease))
    )
    (asserts! (or is-owner is-tenant) (err err-unauthorized))
    (asserts! (get is-active lease) (err err-lease-not-active))
    
    (if lease-completed
      (begin
        (unwrap! (as-contract (stx-transfer? deposit tx-sender (get tenant lease))) (err err-insufficient-payment))
        (map-set leases
          { lease-id: lease-id }
          (merge lease { is-active: false })
        )
        (map-delete property-leases { property-id: (get property-id lease) })
        (ok true)
      )
      (if is-owner
        (begin
          (map-set leases
            { lease-id: lease-id }
            (merge lease { is-active: false })
          )
          (map-delete property-leases { property-id: (get property-id lease) })
          (map-set owner-balances
            { owner: (get owner property) }
            { balance: (+ (get balance (get-owner-balance (get owner property))) deposit) }
          )
          (ok true)
        )
        (err err-early-termination)
      )
    )
  )
)

(define-public (withdraw-earnings)
  (let
    (
      (balance-data (get-owner-balance tx-sender))
      (amount (get balance balance-data))
    )
    (asserts! (> amount u0) (err err-no-balance))
    
    (unwrap! (as-contract (stx-transfer? amount tx-sender tx-sender)) (err err-no-balance))
    
    (map-set owner-balances
      { owner: tx-sender }
      { balance: u0 }
    )
    (ok amount)
  )
)

(define-public (update-property-rate (property-id uint) (new-monthly-rate uint))
  (let
    (
      (property (unwrap! (map-get? properties { property-id: property-id }) (err err-not-found)))
    )
    (asserts! (is-eq tx-sender (get owner property)) (err err-unauthorized))
    (asserts! (> new-monthly-rate u0) (err err-invalid-amount))
    (asserts! (is-none (map-get? property-leases { property-id: property-id })) (err err-property-occupied))
    
    (map-set properties
      { property-id: property-id }
      (merge property { monthly-rate: new-monthly-rate })
    )
    (ok true)
  )
)

(define-public (withdraw-platform-earnings)
  (let
    (
      (amount (var-get platform-earnings))
    )
    (asserts! (is-eq tx-sender contract-owner) (err err-owner-only))
    (asserts! (> amount u0) (err err-no-balance))
    
    (unwrap! (as-contract (stx-transfer? amount tx-sender contract-owner)) (err err-no-balance))
    (var-set platform-earnings u0)
    (ok amount)
  )
)

;; title: vr-property-lease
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

