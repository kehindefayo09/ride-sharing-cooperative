;; Ride Coordination Smart Contract
;; Match riders with available drivers based on location and preferences

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u700))
(define-constant ERR-RIDE-NOT-FOUND (err u701))
(define-constant ERR-DRIVER-NOT-FOUND (err u702))
(define-constant ERR-INVALID-STATUS (err u703))
(define-constant ERR-ALREADY-EXISTS (err u704))
(define-constant ERR-INSUFFICIENT-FUNDS (err u705))
(define-constant ERR-INVALID-DATA (err u706))

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var ride-id-counter uint u0)
(define-data-var driver-id-counter uint u0)
(define-data-var rider-id-counter uint u0)

;; Ride status constants
(define-constant STATUS-REQUESTED u1)
(define-constant STATUS-MATCHED u2)
(define-constant STATUS-IN-PROGRESS u3)
(define-constant STATUS-COMPLETED u4)
(define-constant STATUS-CANCELLED u5)

;; Driver status constants
(define-constant DRIVER-OFFLINE u0)
(define-constant DRIVER-AVAILABLE u1)
(define-constant DRIVER-BUSY u2)

;; Data maps
(define-map drivers
  { driver-id: uint }
  {
    driver-address: principal,
    name: (string-ascii 100),
    vehicle-info: (string-ascii 200),
    license-number: (string-ascii 50),
    status: uint,
    current-location: (string-ascii 100),
    rating: uint,
    total-trips: uint,
    joined-at: uint,
    verified: bool
  }
)

(define-map riders
  { rider-id: uint }
  {
    rider-address: principal,
    name: (string-ascii 100),
    phone: (string-ascii 20),
    rating: uint,
    total-trips: uint,
    joined-at: uint,
    verified: bool
  }
)

(define-map ride-requests
  { ride-id: uint }
  {
    rider-id: uint,
    pickup-location: (string-ascii 200),
    destination: (string-ascii 200),
    requested-at: uint,
    pickup-time: uint,
    ride-type: (string-ascii 50),
    price-offered: uint,
    status: uint,
    matched-driver-id: (optional uint),
    trip-distance: uint
  }
)

(define-map active-trips
  { ride-id: uint }
  {
    driver-id: uint,
    rider-id: uint,
    started-at: uint,
    pickup-confirmed-at: (optional uint),
    completed-at: (optional uint),
    final-price: uint,
    driver-location: (string-ascii 100),
    trip-status: uint
  }
)

(define-map driver-earnings
  { driver-id: uint, trip-date: uint }
  {
    total-earned: uint,
    trips-completed: uint,
    bonus-earned: uint,
    rating-sum: uint
  }
)

(define-map ride-ratings
  { ride-id: uint }
  {
    rider-rating: (optional uint),
    driver-rating: (optional uint),
    rider-feedback: (string-ascii 300),
    driver-feedback: (string-ascii 300),
    rated-at: uint
  }
)

;; Private functions
(define-private (is-contract-owner)
  (is-eq tx-sender (var-get contract-owner))
)

(define-private (is-driver-owner (driver-id uint))
  (match (map-get? drivers { driver-id: driver-id })
    driver (is-eq tx-sender (get driver-address driver))
    false
  )
)

(define-private (is-rider-owner (rider-id uint))
  (match (map-get? riders { rider-id: rider-id })
    rider (is-eq tx-sender (get rider-address rider))
    false
  )
)

(define-private (is-valid-status (status uint))
  (and (>= status STATUS-REQUESTED) (<= status STATUS-CANCELLED))
)

(define-private (calculate-price (distance uint) (ride-type (string-ascii 50)))
  ;; Simplified pricing: base rate + distance rate
  (let (
    (base-rate u500) ;; Base rate in micro-STX
    (distance-rate u100) ;; Rate per unit distance
  )
    (+ base-rate (* distance distance-rate))
  )
)

(define-private (update-driver-rating (driver-id uint) (new-rating uint))
  (match (map-get? drivers { driver-id: driver-id })
    driver
    (let (
      (current-total (* (get rating driver) (get total-trips driver)))
      (new-total (+ current-total new-rating))
      (new-trip-count (+ (get total-trips driver) u1))
      (new-average (/ new-total new-trip-count))
    )
      (map-set drivers
        { driver-id: driver-id }
        (merge driver {
          rating: new-average,
          total-trips: new-trip-count
        })
      )
    )
    false
  )
)

;; Public functions

;; Register as a driver
(define-public (register-driver 
    (name (string-ascii 100))
    (vehicle-info (string-ascii 200))
    (license-number (string-ascii 50))
    (initial-location (string-ascii 100))
  )
  (let (
    (new-driver-id (+ (var-get driver-id-counter) u1))
  )
    (asserts! (> (len name) u0) ERR-INVALID-DATA)
    (asserts! (> (len license-number) u0) ERR-INVALID-DATA)
    
    (map-set drivers
      { driver-id: new-driver-id }
      {
        driver-address: tx-sender,
        name: name,
        vehicle-info: vehicle-info,
        license-number: license-number,
        status: DRIVER-OFFLINE,
        current-location: initial-location,
        rating: u500, ;; Starting rating (5.0 out of 10)
        total-trips: u0,
        joined-at: burn-block-height,
        verified: false
      }
    )
    
    (var-set driver-id-counter new-driver-id)
    (ok new-driver-id)
  )
)

;; Register as a rider
(define-public (register-rider
    (name (string-ascii 100))
    (phone (string-ascii 20))
  )
  (let (
    (new-rider-id (+ (var-get rider-id-counter) u1))
  )
    (asserts! (> (len name) u0) ERR-INVALID-DATA)
    
    (map-set riders
      { rider-id: new-rider-id }
      {
        rider-address: tx-sender,
        name: name,
        phone: phone,
        rating: u500, ;; Starting rating
        total-trips: u0,
        joined-at: burn-block-height,
        verified: false
      }
    )
    
    (var-set rider-id-counter new-rider-id)
    (ok new-rider-id)
  )
)

;; Set driver availability status
(define-public (set-driver-status (driver-id uint) (new-status uint) (location (string-ascii 100)))
  (begin
    (asserts! (is-driver-owner driver-id) ERR-NOT-AUTHORIZED)
    (asserts! (<= new-status DRIVER-BUSY) ERR-INVALID-DATA)
    
    (match (map-get? drivers { driver-id: driver-id })
      driver
      (begin
        (map-set drivers
          { driver-id: driver-id }
          (merge driver {
            status: new-status,
            current-location: location
          })
        )
        (ok true)
      )
      ERR-DRIVER-NOT-FOUND
    )
  )
)

;; Request a ride
(define-public (request-ride
    (rider-id uint)
    (pickup-location (string-ascii 200))
    (destination (string-ascii 200))
    (pickup-time uint)
    (ride-type (string-ascii 50))
    (distance uint)
  )
  (let (
    (new-ride-id (+ (var-get ride-id-counter) u1))
    (calculated-price (calculate-price distance ride-type))
  )
    (asserts! (is-rider-owner rider-id) ERR-NOT-AUTHORIZED)
    (asserts! (> (len pickup-location) u0) ERR-INVALID-DATA)
    (asserts! (> (len destination) u0) ERR-INVALID-DATA)
    (asserts! (> distance u0) ERR-INVALID-DATA)
    
    (map-set ride-requests
      { ride-id: new-ride-id }
      {
        rider-id: rider-id,
        pickup-location: pickup-location,
        destination: destination,
        requested-at: burn-block-height,
        pickup-time: pickup-time,
        ride-type: ride-type,
        price-offered: calculated-price,
        status: STATUS-REQUESTED,
        matched-driver-id: none,
        trip-distance: distance
      }
    )
    
    (var-set ride-id-counter new-ride-id)
    (ok new-ride-id)
  )
)

;; Accept a ride request (by driver)
(define-public (accept-ride (ride-id uint) (driver-id uint))
  (begin
    (asserts! (is-driver-owner driver-id) ERR-NOT-AUTHORIZED)
    
    (match (map-get? ride-requests { ride-id: ride-id })
      ride-request
      (match (map-get? drivers { driver-id: driver-id })
        driver
        (begin
          (asserts! (is-eq (get status driver) DRIVER-AVAILABLE) ERR-INVALID-STATUS)
          
          ;; Update ride request status
          (map-set ride-requests
            { ride-id: ride-id }
            (merge ride-request {
              status: STATUS-MATCHED,
              matched-driver-id: (some driver-id)
            })
          )
          
          ;; Set driver as busy
          (map-set drivers
            { driver-id: driver-id }
            (merge driver { status: DRIVER-BUSY })
          )
          
          ;; Create active trip
          (map-set active-trips
            { ride-id: ride-id }
            {
              driver-id: driver-id,
              rider-id: (get rider-id ride-request),
              started-at: burn-block-height,
              pickup-confirmed-at: none,
              completed-at: none,
              final-price: (get price-offered ride-request),
              driver-location: (get current-location driver),
              trip-status: STATUS-MATCHED
            }
          )
          
          (ok true)
        )
        ERR-DRIVER-NOT-FOUND
      )
      ERR-RIDE-NOT-FOUND
    )
  )
)

;; Start trip (when driver picks up rider)
(define-public (start-trip (ride-id uint))
  (match (map-get? active-trips { ride-id: ride-id })
    trip
    (begin
      (asserts! (is-driver-owner (get driver-id trip)) ERR-NOT-AUTHORIZED)
      
      (map-set active-trips
        { ride-id: ride-id }
        (merge trip {
          pickup-confirmed-at: (some burn-block-height),
          trip-status: STATUS-IN-PROGRESS
        })
      )
      
      ;; Update ride request status
      (match (map-get? ride-requests { ride-id: ride-id })
        ride-request
        (map-set ride-requests
          { ride-id: ride-id }
          (merge ride-request { status: STATUS-IN-PROGRESS })
        )
        false
      )
      
      (ok true)
    )
    ERR-RIDE-NOT-FOUND
  )
)

;; Complete trip
(define-public (complete-trip (ride-id uint))
  (match (map-get? active-trips { ride-id: ride-id })
    trip
    (begin
      (asserts! (is-driver-owner (get driver-id trip)) ERR-NOT-AUTHORIZED)
      
      ;; Update trip completion
      (map-set active-trips
        { ride-id: ride-id }
        (merge trip {
          completed-at: (some burn-block-height),
          trip-status: STATUS-COMPLETED
        })
      )
      
      ;; Update ride request status
      (match (map-get? ride-requests { ride-id: ride-id })
        ride-request
        (map-set ride-requests
          { ride-id: ride-id }
          (merge ride-request { status: STATUS-COMPLETED })
        )
        false
      )
      
      ;; Set driver back to available
      (match (map-get? drivers { driver-id: (get driver-id trip) })
        driver
        (map-set drivers
          { driver-id: (get driver-id trip) }
          (merge driver { status: DRIVER-AVAILABLE })
        )
        false
      )
      
      (ok true)
    )
    ERR-RIDE-NOT-FOUND
  )
)

;; Rate trip
(define-public (rate-trip (ride-id uint) (rating uint) (feedback (string-ascii 300)) (is-driver bool))
  (begin
    (asserts! (<= rating u1000) ERR-INVALID-DATA) ;; Max 10.0 rating
    
    (match (map-get? active-trips { ride-id: ride-id })
      trip
      (if is-driver
        ;; Driver rating rider
        (begin
          (asserts! (is-driver-owner (get driver-id trip)) ERR-NOT-AUTHORIZED)
          
          (match (map-get? ride-ratings { ride-id: ride-id })
            existing-rating
            (map-set ride-ratings
              { ride-id: ride-id }
              (merge existing-rating {
                driver-rating: (some rating),
                driver-feedback: feedback
              })
            )
            (map-set ride-ratings
              { ride-id: ride-id }
              {
                rider-rating: none,
                driver-rating: (some rating),
                rider-feedback: "",
                driver-feedback: feedback,
                rated-at: burn-block-height
              }
            )
          )
          (ok true)
        )
        ;; Rider rating driver
        (begin
          (asserts! (is-rider-owner (get rider-id trip)) ERR-NOT-AUTHORIZED)
          
          (match (map-get? ride-ratings { ride-id: ride-id })
            existing-rating
            (map-set ride-ratings
              { ride-id: ride-id }
              (merge existing-rating {
                rider-rating: (some rating),
                rider-feedback: feedback
              })
            )
            (map-set ride-ratings
              { ride-id: ride-id }
              {
                rider-rating: (some rating),
                driver-rating: none,
                rider-feedback: feedback,
                driver-feedback: "",
                rated-at: burn-block-height
              }
            )
          )
          
          ;; Update driver's overall rating
          (update-driver-rating (get driver-id trip) rating)
          (ok true)
        )
      )
      ERR-RIDE-NOT-FOUND
    )
  )
)

;; Read-only functions

;; Get driver details
(define-read-only (get-driver (driver-id uint))
  (map-get? drivers { driver-id: driver-id })
)

;; Get rider details
(define-read-only (get-rider (rider-id uint))
  (map-get? riders { rider-id: rider-id })
)

;; Get ride request
(define-read-only (get-ride-request (ride-id uint))
  (map-get? ride-requests { ride-id: ride-id })
)

;; Get active trip
(define-read-only (get-active-trip (ride-id uint))
  (map-get? active-trips { ride-id: ride-id })
)

;; Get ride rating
(define-read-only (get-ride-rating (ride-id uint))
  (map-get? ride-ratings { ride-id: ride-id })
)

;; Get counters
(define-read-only (get-counters)
  {
    drivers: (var-get driver-id-counter),
    riders: (var-get rider-id-counter),
    rides: (var-get ride-id-counter)
  }
)
