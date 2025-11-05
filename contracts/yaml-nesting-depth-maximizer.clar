;; yaml-nesting-depth-maximizer
;; Ensures all configuration files achieve at least 14 levels of nesting depth
;; before any operations can execute. This contract validates YAML complexity.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-insufficient-depth (err u101))
(define-constant err-invalid-config (err u102))
(define-constant err-config-not-found (err u103))
(define-constant err-already-validated (err u104))
(define-constant err-validation-failed (err u105))
(define-constant min-nesting-depth u14)

;; Data Variables
(define-data-var total-configs-validated uint u0)
(define-data-var validation-enabled bool true)
(define-data-var max-depth-achieved uint u0)

;; Data Maps
(define-map config-registry
  { config-id: uint }
  {
    owner: principal,
    depth: uint,
    validated: bool,
    timestamp: uint,
    complexity-score: uint,
    name: (string-ascii 64)
  }
)

(define-map user-configs
  { user: principal }
  { config-count: uint, total-depth: uint }
)

(define-map depth-levels
  { level: uint }
  { count: uint, descriptions: (list 10 (string-ascii 128)) }
)

(define-map validation-history
  { config-id: uint, validator: principal }
  { validation-time: uint, depth-verified: uint, passed: bool }
)

;; Private Functions
(define-private (calculate-complexity-score (depth uint))
  (if (>= depth min-nesting-depth)
    (* depth (- depth min-nesting-depth))
    u0
  )
)

(define-private (is-valid-depth (depth uint))
  (>= depth min-nesting-depth)
)

(define-private (update-max-depth (new-depth uint))
  (begin
    (let ((current-max (var-get max-depth-achieved)))
      (if (> new-depth current-max)
        (var-set max-depth-achieved new-depth)
        true
      )
    )
    true
  )
)

(define-private (increment-depth-level-count (level uint))
  (let (
    (current-data (default-to 
      { count: u0, descriptions: (list) }
      (map-get? depth-levels { level: level })
    ))
  )
    (map-set depth-levels
      { level: level }
      { 
        count: (+ (get count current-data) u1),
        descriptions: (get descriptions current-data)
      }
    )
  )
)

(define-private (update-user-stats (user principal) (depth uint))
  (let (
    (current-stats (default-to 
      { config-count: u0, total-depth: u0 }
      (map-get? user-configs { user: user })
    ))
  )
    (map-set user-configs
      { user: user }
      {
        config-count: (+ (get config-count current-stats) u1),
        total-depth: (+ (get total-depth current-stats) depth)
      }
    )
  )
)

;; Read-Only Functions
(define-read-only (get-config-info (config-id uint))
  (ok (map-get? config-registry { config-id: config-id }))
)

(define-read-only (get-user-stats (user principal))
  (ok (map-get? user-configs { user: user }))
)

(define-read-only (get-validation-status (config-id uint))
  (match (map-get? config-registry { config-id: config-id })
    config (ok (get validated config))
    err-config-not-found
  )
)

(define-read-only (get-total-validated)
  (ok (var-get total-configs-validated))
)

(define-read-only (get-max-depth-achieved)
  (ok (var-get max-depth-achieved))
)

(define-read-only (get-min-required-depth)
  (ok min-nesting-depth)
)

(define-read-only (is-validation-enabled)
  (ok (var-get validation-enabled))
)

(define-read-only (get-depth-level-stats (level uint))
  (ok (map-get? depth-levels { level: level }))
)

(define-read-only (calculate-depth-percentage (depth uint))
  (ok (/ (* depth u100) min-nesting-depth))
)

(define-read-only (get-validation-history (config-id uint) (validator principal))
  (ok (map-get? validation-history 
    { config-id: config-id, validator: validator }
  ))
)

;; Public Functions
(define-public (register-config (config-id uint) (depth uint) (name (string-ascii 64)))
  (let (
    (complexity (calculate-complexity-score depth))
    (caller tx-sender)
  )
    (asserts! (var-get validation-enabled) err-validation-failed)
    (asserts! (is-none (map-get? config-registry { config-id: config-id })) 
      err-already-validated)
    
    (map-set config-registry
      { config-id: config-id }
      {
        owner: caller,
        depth: depth,
        validated: false,
        timestamp: stacks-block-height,
        complexity-score: complexity,
        name: name
      }
    )
    
    (update-user-stats caller depth)
    (ok config-id)
  )
)

(define-public (validate-config (config-id uint))
  (let (
    (config (unwrap! (map-get? config-registry { config-id: config-id }) 
      err-config-not-found))
    (depth (get depth config))
    (caller tx-sender)
  )
    (asserts! (var-get validation-enabled) err-validation-failed)
    (asserts! (not (get validated config)) err-already-validated)
    (asserts! (is-valid-depth depth) err-insufficient-depth)
    
    (map-set config-registry
      { config-id: config-id }
      (merge config { validated: true })
    )
    
    (map-set validation-history
      { config-id: config-id, validator: caller }
      {
        validation-time: stacks-block-height,
        depth-verified: depth,
        passed: true
      }
    )
    
    (var-set total-configs-validated (+ (var-get total-configs-validated) u1))
    (update-max-depth depth)
    (increment-depth-level-count depth)
    
    (ok true)
  )
)

(define-public (submit-and-validate (config-id uint) (depth uint) (name (string-ascii 64)))
  (begin
    (try! (register-config config-id depth name))
    (validate-config config-id)
  )
)

(define-public (revoke-validation (config-id uint))
  (let (
    (config (unwrap! (map-get? config-registry { config-id: config-id }) 
      err-config-not-found))
  )
    (asserts! (is-eq tx-sender (get owner config)) err-owner-only)
    (asserts! (get validated config) err-invalid-config)
    
    (map-set config-registry
      { config-id: config-id }
      (merge config { validated: false })
    )
    
    (var-set total-configs-validated (- (var-get total-configs-validated) u1))
    (ok true)
  )
)

(define-public (toggle-validation)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set validation-enabled (not (var-get validation-enabled)))
    (ok (var-get validation-enabled))
  )
)

(define-public (update-config-depth (config-id uint) (new-depth uint))
  (let (
    (config (unwrap! (map-get? config-registry { config-id: config-id }) 
      err-config-not-found))
  )
    (asserts! (is-eq tx-sender (get owner config)) err-owner-only)
    (asserts! (not (get validated config)) err-already-validated)
    
    (map-set config-registry
      { config-id: config-id }
      (merge config { 
        depth: new-depth,
        complexity-score: (calculate-complexity-score new-depth)
      })
    )
    
    (ok true)
  )
)
