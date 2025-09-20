;; Safety Verification Smart Contract
;; Driver background checks and vehicle safety certification tracking

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u900))
(define-constant ERR-DRIVER-NOT-FOUND (err u901))
(define-constant ERR-VERIFICATION-NOT-FOUND (err u902))
(define-constant ERR-INVALID-DATA (err u903))
(define-constant ERR-ALREADY-VERIFIED (err u904))
(define-constant ERR-EXPIRED-DOCUMENT (err u905))

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var verification-id-counter uint u0)
(define-data-var incident-id-counter uint u0)

;; Verification types
(define-constant BACKGROUND-CHECK u1)
(define-constant LICENSE-VERIFICATION u2)
(define-constant VEHICLE-INSPECTION u3)
(define-constant INSURANCE-VERIFICATION u4)
(define-constant COMMUNITY-REFERENCE u5)

;; Verification status
(define-constant STATUS-PENDING u1)
(define-constant STATUS-APPROVED u2)
(define-constant STATUS-REJECTED u3)
(define-constant STATUS-EXPIRED u4)

;; Data maps
(define-map driver-verifications
  { driver-id: uint }
  {
    background-check-status: uint,
    license-verified: bool,
    license-expiry: uint,
    vehicle-inspected: bool,
    vehicle-inspection-date: uint,
    insurance-verified: bool,
    insurance-expiry: uint,
    community-references: uint,
    overall-status: uint,
    verified-at: (optional uint),
    last-updated: uint
  }
)

(define-map verification-records
  { verification-id: uint }
  {
    driver-id: uint,
    verification-type: uint,
    document-hash: (string-ascii 64),
    verifier: principal,
    status: uint,
    submitted-at: uint,
    verified-at: (optional uint),
    expiry-date: uint,
    notes: (string-ascii 500)
  }
)

(define-map vehicle-inspections
  { driver-id: uint }
  {
    vehicle-make: (string-ascii 50),
    vehicle-model: (string-ascii 50),
    vehicle-year: uint,
    license-plate: (string-ascii 20),
    inspection-date: uint,
    next-inspection-due: uint,
    inspector: principal,
    safety-rating: uint,
    passed: bool,
    issues-found: (string-ascii 500)
  }
)

(define-map safety-incidents
  { incident-id: uint }
  {
    driver-id: uint,
    incident-type: (string-ascii 50),
    description: (string-ascii 1000),
    severity: uint,
    reported-by: principal,
    reported-at: uint,
    resolved: bool,
    resolution-notes: (string-ascii 500),
    action-taken: (string-ascii 300)
  }
)

(define-map community-ratings
  { driver-id: uint }
  {
    total-ratings: uint,
    average-safety-score: uint,
    positive-feedback: uint,
    negative-feedback: uint,
    last-rating-date: uint
  }
)

;; Private functions
(define-private (is-contract-owner)
  (is-eq tx-sender (var-get contract-owner))
)

(define-private (is-authorized-verifier)
  ;; In a real implementation, this would check against a list of authorized verifiers
  (is-contract-owner)
)

(define-private (is-document-expired (expiry-date uint))
  (< expiry-date burn-block-height)
)

(define-private (calculate-overall-verification-status (driver-id uint))
  (match (map-get? driver-verifications { driver-id: driver-id })
    verification
    (if (and 
          (is-eq (get background-check-status verification) STATUS-APPROVED)
          (get license-verified verification)
          (get vehicle-inspected verification)
          (get insurance-verified verification)
          (>= (get community-references verification) u3)
        )
      STATUS-APPROVED
      STATUS-PENDING
    )
    STATUS-PENDING
  )
)

;; Public functions

;; Initialize driver verification record
(define-public (initialize-driver-verification (driver-id uint))
  (begin
    (asserts! (> driver-id u0) ERR-INVALID-DATA)
    
    (map-set driver-verifications
      { driver-id: driver-id }
      {
        background-check-status: STATUS-PENDING,
        license-verified: false,
        license-expiry: u0,
        vehicle-inspected: false,
        vehicle-inspection-date: u0,
        insurance-verified: false,
        insurance-expiry: u0,
        community-references: u0,
        overall-status: STATUS-PENDING,
        verified-at: none,
        last-updated: burn-block-height
      }
    )
    (ok true)
  )
)

;; Submit verification document
(define-public (submit-verification
    (driver-id uint)
    (verification-type uint)
    (document-hash (string-ascii 64))
    (expiry-date uint)
    (notes (string-ascii 500))
  )
  (let (
    (new-verification-id (+ (var-get verification-id-counter) u1))
  )
    (asserts! (> driver-id u0) ERR-INVALID-DATA)
    (asserts! (<= verification-type COMMUNITY-REFERENCE) ERR-INVALID-DATA)
    (asserts! (> (len document-hash) u0) ERR-INVALID-DATA)
    (asserts! (> expiry-date burn-block-height) ERR-EXPIRED-DOCUMENT)
    
    (map-set verification-records
      { verification-id: new-verification-id }
      {
        driver-id: driver-id,
        verification-type: verification-type,
        document-hash: document-hash,
        verifier: tx-sender,
        status: STATUS-PENDING,
        submitted-at: burn-block-height,
        verified-at: none,
        expiry-date: expiry-date,
        notes: notes
      }
    )
    
    (var-set verification-id-counter new-verification-id)
    (ok new-verification-id)
  )
)

;; Approve verification
(define-public (approve-verification (verification-id uint))
  (begin
    (asserts! (is-authorized-verifier) ERR-NOT-AUTHORIZED)
    
    (match (map-get? verification-records { verification-id: verification-id })
      verification
      (let (
        (driver-id (get driver-id verification))
        (verification-type (get verification-type verification))
      )
        ;; Update verification record
        (map-set verification-records
          { verification-id: verification-id }
          (merge verification {
            status: STATUS-APPROVED,
            verified-at: (some burn-block-height)
          })
        )
        
        ;; Update driver verification status based on type
        (match (map-get? driver-verifications { driver-id: driver-id })
          driver-verification
          (let (
            (updated-verification
              (if (is-eq verification-type BACKGROUND-CHECK)
                (merge driver-verification { background-check-status: STATUS-APPROVED })
                (if (is-eq verification-type LICENSE-VERIFICATION)
                  (merge driver-verification { 
                    license-verified: true, 
                    license-expiry: (get expiry-date verification) 
                  })
                  (if (is-eq verification-type VEHICLE-INSPECTION)
                    (merge driver-verification { 
                      vehicle-inspected: true,
                      vehicle-inspection-date: burn-block-height 
                    })
                    (if (is-eq verification-type INSURANCE-VERIFICATION)
                      (merge driver-verification { 
                        insurance-verified: true,
                        insurance-expiry: (get expiry-date verification) 
                      })
                      (if (is-eq verification-type COMMUNITY-REFERENCE)
                        (merge driver-verification { 
                          community-references: (+ (get community-references driver-verification) u1) 
                        })
                        driver-verification
                      )
                    )
                  )
                )
              )
            )
            (overall-status (calculate-overall-verification-status driver-id))
          )
            (map-set driver-verifications
              { driver-id: driver-id }
              (merge updated-verification {
                overall-status: overall-status,
                verified-at: (if (is-eq overall-status STATUS-APPROVED) 
                               (some burn-block-height) 
                               (get verified-at updated-verification)),
                last-updated: burn-block-height
              })
            )
          )
          false
        )
        (ok true)
      )
      ERR-VERIFICATION-NOT-FOUND
    )
  )
)

;; Conduct vehicle inspection
(define-public (conduct-vehicle-inspection
    (driver-id uint)
    (vehicle-make (string-ascii 50))
    (vehicle-model (string-ascii 50))
    (vehicle-year uint)
    (license-plate (string-ascii 20))
    (safety-rating uint)
    (passed bool)
    (issues-found (string-ascii 500))
  )
  (begin
    (asserts! (is-authorized-verifier) ERR-NOT-AUTHORIZED)
    (asserts! (> driver-id u0) ERR-INVALID-DATA)
    (asserts! (<= safety-rating u100) ERR-INVALID-DATA)
    
    (map-set vehicle-inspections
      { driver-id: driver-id }
      {
        vehicle-make: vehicle-make,
        vehicle-model: vehicle-model,
        vehicle-year: vehicle-year,
        license-plate: license-plate,
        inspection-date: burn-block-height,
        next-inspection-due: (+ burn-block-height u365), ;; 1 year from now
        inspector: tx-sender,
        safety-rating: safety-rating,
        passed: passed,
        issues-found: issues-found
      }
    )
    
    ;; Update driver verification status if passed
    (if passed
      (match (map-get? driver-verifications { driver-id: driver-id })
        driver-verification
        (map-set driver-verifications
          { driver-id: driver-id }
          (merge driver-verification {
            vehicle-inspected: true,
            vehicle-inspection-date: burn-block-height,
            last-updated: burn-block-height
          })
        )
        false
      )
      true
    )
    
    (ok true)
  )
)

;; Report safety incident
(define-public (report-safety-incident
    (driver-id uint)
    (incident-type (string-ascii 50))
    (description (string-ascii 1000))
    (severity uint)
  )
  (let (
    (new-incident-id (+ (var-get incident-id-counter) u1))
  )
    (asserts! (> driver-id u0) ERR-INVALID-DATA)
    (asserts! (> (len incident-type) u0) ERR-INVALID-DATA)
    (asserts! (> (len description) u0) ERR-INVALID-DATA)
    (asserts! (<= severity u10) ERR-INVALID-DATA)
    
    (map-set safety-incidents
      { incident-id: new-incident-id }
      {
        driver-id: driver-id,
        incident-type: incident-type,
        description: description,
        severity: severity,
        reported-by: tx-sender,
        reported-at: burn-block-height,
        resolved: false,
        resolution-notes: "",
        action-taken: ""
      }
    )
    
    (var-set incident-id-counter new-incident-id)
    (ok new-incident-id)
  )
)

;; Resolve safety incident
(define-public (resolve-safety-incident
    (incident-id uint)
    (resolution-notes (string-ascii 500))
    (action-taken (string-ascii 300))
  )
  (begin
    (asserts! (is-authorized-verifier) ERR-NOT-AUTHORIZED)
    
    (match (map-get? safety-incidents { incident-id: incident-id })
      incident
      (begin
        (map-set safety-incidents
          { incident-id: incident-id }
          (merge incident {
            resolved: true,
            resolution-notes: resolution-notes,
            action-taken: action-taken
          })
        )
        (ok true)
      )
      ERR-VERIFICATION-NOT-FOUND
    )
  )
)

;; Submit community safety rating
(define-public (submit-safety-rating (driver-id uint) (safety-score uint) (is-positive bool))
  (begin
    (asserts! (> driver-id u0) ERR-INVALID-DATA)
    (asserts! (<= safety-score u100) ERR-INVALID-DATA)
    
    (match (map-get? community-ratings { driver-id: driver-id })
      ratings
      (let (
        (new-total (+ (get total-ratings ratings) u1))
        (current-total-score (* (get average-safety-score ratings) (get total-ratings ratings)))
        (new-total-score (+ current-total-score safety-score))
        (new-average (/ new-total-score new-total))
        (new-positive (if is-positive (+ (get positive-feedback ratings) u1) (get positive-feedback ratings)))
        (new-negative (if is-positive (get negative-feedback ratings) (+ (get negative-feedback ratings) u1)))
      )
        (map-set community-ratings
          { driver-id: driver-id }
          {
            total-ratings: new-total,
            average-safety-score: new-average,
            positive-feedback: new-positive,
            negative-feedback: new-negative,
            last-rating-date: burn-block-height
          }
        )
      )
      (map-set community-ratings
        { driver-id: driver-id }
        {
          total-ratings: u1,
          average-safety-score: safety-score,
          positive-feedback: (if is-positive u1 u0),
          negative-feedback: (if is-positive u0 u1),
          last-rating-date: burn-block-height
        }
      )
    )
    (ok true)
  )
)

;; Read-only functions

;; Get driver verification status
(define-read-only (get-driver-verification (driver-id uint))
  (map-get? driver-verifications { driver-id: driver-id })
)

;; Get verification record
(define-read-only (get-verification-record (verification-id uint))
  (map-get? verification-records { verification-id: verification-id })
)

;; Get vehicle inspection
(define-read-only (get-vehicle-inspection (driver-id uint))
  (map-get? vehicle-inspections { driver-id: driver-id })
)

;; Get safety incident
(define-read-only (get-safety-incident (incident-id uint))
  (map-get? safety-incidents { incident-id: incident-id })
)

;; Get community ratings
(define-read-only (get-community-ratings (driver-id uint))
  (map-get? community-ratings { driver-id: driver-id })
)

;; Check if driver is fully verified
(define-read-only (is-driver-verified (driver-id uint))
  (match (map-get? driver-verifications { driver-id: driver-id })
    verification (is-eq (get overall-status verification) STATUS-APPROVED)
    false
  )
)

;; Get counters
(define-read-only (get-counters)
  {
    verifications: (var-get verification-id-counter),
    incidents: (var-get incident-id-counter)
  }
)
