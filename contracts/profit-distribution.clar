;; Profit Distribution Smart Contract
;; Fair distribution of ride earnings among driver-owners

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u800))
(define-constant ERR-INSUFFICIENT-FUNDS (err u801))
(define-constant ERR-INVALID-DATA (err u802))
(define-constant ERR-DRIVER-NOT-FOUND (err u803))
(define-constant ERR-ALREADY-DISTRIBUTED (err u804))

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var total-treasury uint u0)
(define-data-var distribution-counter uint u0)
(define-data-var cooperative-fee-percentage uint u15) ;; 15% platform fee

;; Distribution periods
(define-constant DAILY-PERIOD u1)
(define-constant WEEKLY-PERIOD u7)
(define-constant MONTHLY-PERIOD u30)

;; Data maps
(define-map driver-ownership
  { driver-id: uint }
  {
    equity-shares: uint,
    total-earnings: uint,
    trips-completed: uint,
    performance-score: uint,
    joined-date: uint,
    active: bool
  }
)

(define-map profit-distributions
  { distribution-id: uint }
  {
    period-start: uint,
    period-end: uint,
    total-revenue: uint,
    cooperative-fee: uint,
    distributable-amount: uint,
    drivers-count: uint,
    distributed-at: uint
  }
)

(define-map driver-payouts
  { distribution-id: uint, driver-id: uint }
  {
    base-earnings: uint,
    performance-bonus: uint,
    equity-dividend: uint,
    total-payout: uint,
    paid: bool
  }
)

(define-map cooperative-treasury
  { fund-type: (string-ascii 50) }
  {
    balance: uint,
    allocated: uint,
    spent: uint,
    last-updated: uint
  }
)

(define-map performance-metrics
  { driver-id: uint, period: uint }
  {
    trips-completed: uint,
    total-earnings: uint,
    average-rating: uint,
    bonus-earned: uint,
    performance-tier: uint
  }
)

;; Private functions
(define-private (is-contract-owner)
  (is-eq tx-sender (var-get contract-owner))
)

(define-private (calculate-cooperative-fee (amount uint))
  (/ (* amount (var-get cooperative-fee-percentage)) u100)
)

(define-private (calculate-performance-bonus (base-earnings uint) (performance-score uint))
  (if (>= performance-score u90)
    (/ (* base-earnings u20) u100) ;; 20% bonus for top performers
    (if (>= performance-score u80)
      (/ (* base-earnings u10) u100) ;; 10% bonus for good performers
      u0 ;; No bonus for below-average performers
    )
  )
)

(define-private (calculate-equity-dividend (equity-shares uint) (total-profit uint) (total-shares uint))
  (if (> total-shares u0)
    (/ (* equity-shares total-profit) total-shares)
    u0
  )
)

;; Public functions

;; Initialize driver ownership
(define-public (initialize-driver-ownership (driver-id uint) (initial-shares uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (> initial-shares u0) ERR-INVALID-DATA)
    
    (map-set driver-ownership
      { driver-id: driver-id }
      {
        equity-shares: initial-shares,
        total-earnings: u0,
        trips-completed: u0,
        performance-score: u500, ;; Starting score 5.0/10
        joined-date: burn-block-height,
        active: true
      }
    )
    (ok true)
  )
)

;; Record trip earnings
(define-public (record-trip-earnings (driver-id uint) (trip-earnings uint) (rating uint))
  (match (map-get? driver-ownership { driver-id: driver-id })
    ownership
    (let (
      (new-total-earnings (+ (get total-earnings ownership) trip-earnings))
      (new-trip-count (+ (get trips-completed ownership) u1))
      (current-rating-total (* (get performance-score ownership) (get trips-completed ownership)))
      (new-rating-total (+ current-rating-total rating))
      (new-average-rating (if (> new-trip-count u0) (/ new-rating-total new-trip-count) u500))
    )
      (map-set driver-ownership
        { driver-id: driver-id }
        (merge ownership {
          total-earnings: new-total-earnings,
          trips-completed: new-trip-count,
          performance-score: new-average-rating
        })
      )
      (ok true)
    )
    ERR-DRIVER-NOT-FOUND
  )
)

;; Distribute profits for a period
(define-public (distribute-profits (period-start uint) (period-end uint) (total-revenue uint) (active-drivers (list 100 uint)))
  (let (
    (new-distribution-id (+ (var-get distribution-counter) u1))
    (cooperative-fee (calculate-cooperative-fee total-revenue))
    (distributable-amount (- total-revenue cooperative-fee))
    (drivers-count (len active-drivers))
  )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (> total-revenue u0) ERR-INVALID-DATA)
    (asserts! (> drivers-count u0) ERR-INVALID-DATA)
    
    ;; Record distribution
    (map-set profit-distributions
      { distribution-id: new-distribution-id }
      {
        period-start: period-start,
        period-end: period-end,
        total-revenue: total-revenue,
        cooperative-fee: cooperative-fee,
        distributable-amount: distributable-amount,
        drivers-count: drivers-count,
        distributed-at: burn-block-height
      }
    )
    
    ;; Add to cooperative treasury
    (match (map-get? cooperative-treasury { fund-type: "operations" })
      treasury
      (map-set cooperative-treasury
        { fund-type: "operations" }
        (merge treasury {
          balance: (+ (get balance treasury) cooperative-fee),
          last-updated: burn-block-height
        })
      )
      (map-set cooperative-treasury
        { fund-type: "operations" }
        {
          balance: cooperative-fee,
          allocated: u0,
          spent: u0,
          last-updated: burn-block-height
        }
      )
    )
    
    (var-set distribution-counter new-distribution-id)
    (var-set total-treasury (+ (var-get total-treasury) cooperative-fee))
    (ok new-distribution-id)
  )
)

;; Calculate and record individual driver payout
(define-public (calculate-driver-payout (distribution-id uint) (driver-id uint) (base-earnings uint))
  (match (map-get? driver-ownership { driver-id: driver-id })
    ownership
    (match (map-get? profit-distributions { distribution-id: distribution-id })
      distribution
      (let (
        (performance-bonus (calculate-performance-bonus base-earnings (get performance-score ownership)))
        (equity-dividend (calculate-equity-dividend (get equity-shares ownership) 
                                                   (/ (get distributable-amount distribution) u2) ;; 50% for equity dividends
                                                   u10000)) ;; Assume total shares of 10,000
        (total-payout (+ base-earnings performance-bonus equity-dividend))
      )
        (map-set driver-payouts
          { distribution-id: distribution-id, driver-id: driver-id }
          {
            base-earnings: base-earnings,
            performance-bonus: performance-bonus,
            equity-dividend: equity-dividend,
            total-payout: total-payout,
            paid: false
          }
        )
        (ok total-payout)
      )
      ERR-INVALID-DATA
    )
    ERR-DRIVER-NOT-FOUND
  )
)

;; Process payout to driver
(define-public (process-payout (distribution-id uint) (driver-id uint))
  (match (map-get? driver-payouts { distribution-id: distribution-id, driver-id: driver-id })
    payout
    (begin
      (asserts! (not (get paid payout)) ERR-ALREADY-DISTRIBUTED)
      
      ;; Mark as paid
      (map-set driver-payouts
        { distribution-id: distribution-id, driver-id: driver-id }
        (merge payout { paid: true })
      )
      
      ;; In a real implementation, this would transfer STX tokens
      ;; For now, we just mark it as processed
      (ok (get total-payout payout))
    )
    ERR-INVALID-DATA
  )
)

;; Award equity shares for exceptional performance
(define-public (award-equity-shares (driver-id uint) (additional-shares uint) (reason (string-ascii 200)))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (> additional-shares u0) ERR-INVALID-DATA)
    
    (match (map-get? driver-ownership { driver-id: driver-id })
      ownership
      (begin
        (map-set driver-ownership
          { driver-id: driver-id }
          (merge ownership {
            equity-shares: (+ (get equity-shares ownership) additional-shares)
          })
        )
        (ok true)
      )
      ERR-DRIVER-NOT-FOUND
    )
  )
)

;; Allocate treasury funds
(define-public (allocate-treasury-funds (fund-type (string-ascii 50)) (amount uint) (purpose (string-ascii 200)))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    
    (match (map-get? cooperative-treasury { fund-type: fund-type })
      treasury
      (begin
        (asserts! (>= (get balance treasury) amount) ERR-INSUFFICIENT-FUNDS)
        
        (map-set cooperative-treasury
          { fund-type: fund-type }
          (merge treasury {
            allocated: (+ (get allocated treasury) amount),
            balance: (- (get balance treasury) amount),
            last-updated: burn-block-height
          })
        )
        (ok true)
      )
      ERR-INVALID-DATA
    )
  )
)

;; Update cooperative fee percentage
(define-public (update-cooperative-fee (new-percentage uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (<= new-percentage u25) ERR-INVALID-DATA) ;; Max 25% fee
    
    (var-set cooperative-fee-percentage new-percentage)
    (ok true)
  )
)

;; Read-only functions

;; Get driver ownership details
(define-read-only (get-driver-ownership (driver-id uint))
  (map-get? driver-ownership { driver-id: driver-id })
)

;; Get profit distribution details
(define-read-only (get-profit-distribution (distribution-id uint))
  (map-get? profit-distributions { distribution-id: distribution-id })
)

;; Get driver payout details
(define-read-only (get-driver-payout (distribution-id uint) (driver-id uint))
  (map-get? driver-payouts { distribution-id: distribution-id, driver-id: driver-id })
)

;; Get treasury balance
(define-read-only (get-treasury-balance (fund-type (string-ascii 50)))
  (map-get? cooperative-treasury { fund-type: fund-type })
)

;; Get performance metrics
(define-read-only (get-performance-metrics (driver-id uint) (period uint))
  (map-get? performance-metrics { driver-id: driver-id, period: period })
)

;; Get current fee percentage
(define-read-only (get-cooperative-fee-percentage)
  (var-get cooperative-fee-percentage)
)

;; Get total treasury
(define-read-only (get-total-treasury)
  (var-get total-treasury)
)

;; Get distribution counter
(define-read-only (get-distribution-counter)
  (var-get distribution-counter)
)
