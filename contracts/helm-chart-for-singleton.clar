;; helm-chart-for-singleton
;; Deploys a one-line cronjob via a 4000-line Helm chart equivalent
;; This contract orchestrates singleton deployments with maximum complexity

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-deployment-not-found (err u201))
(define-constant err-already-deployed (err u202))
(define-constant err-invalid-schedule (err u203))
(define-constant err-deployment-failed (err u204))
(define-constant err-unauthorized (err u205))
(define-constant err-invalid-config (err u206))
(define-constant max-chart-lines u4000)

;; Data Variables
(define-data-var total-deployments uint u0)
(define-data-var active-deployments uint u0)
(define-data-var deployment-enabled bool true)
(define-data-var global-namespace (string-ascii 32) "default")

;; Data Maps
(define-map singleton-registry
  { deployment-id: uint }
  {
    owner: principal,
    cronjob-command: (string-ascii 256),
    schedule: (string-ascii 32),
    deployed: bool,
    deployment-time: uint,
    chart-complexity: uint,
    replicas: uint,
    status: (string-ascii 16)
  }
)

(define-map helm-configurations
  { deployment-id: uint }
  {
    values-count: uint,
    templates-count: uint,
    dependencies-count: uint,
    total-lines: uint,
    namespace: (string-ascii 32)
  }
)

(define-map deployment-metadata
  { deployment-id: uint }
  {
    labels: (list 5 (string-ascii 64)),
    annotations: (list 5 (string-ascii 128)),
    resources-allocated: uint,
    priority: uint
  }
)

(define-map user-deployments
  { user: principal }
  { deployment-count: uint, total-complexity: uint }
)

(define-map cronjob-executions
  { deployment-id: uint, execution-id: uint }
  {
    execution-time: uint,
    status: (string-ascii 16),
    duration: uint
  }
)

;; Private Functions
(define-private (calculate-chart-complexity (lines uint))
  (if (>= lines max-chart-lines)
    (* lines u10)
    (/ (* lines max-chart-lines) u100)
  )
)

(define-private (is-valid-schedule (schedule (string-ascii 32)))
  (> (len schedule) u0)
)

(define-private (validate-deployment-config (chart-lines uint))
  (>= chart-lines max-chart-lines)
)

(define-private (increment-deployment-stats (user principal) (complexity uint))
  (let (
    (current-stats (default-to 
      { deployment-count: u0, total-complexity: u0 }
      (map-get? user-deployments { user: user })
    ))
  )
    (map-set user-deployments
      { user: user }
      {
        deployment-count: (+ (get deployment-count current-stats) u1),
        total-complexity: (+ (get total-complexity current-stats) complexity)
      }
    )
  )
)

(define-private (update-active-count (increment bool))
  (if increment
    (var-set active-deployments (+ (var-get active-deployments) u1))
    (var-set active-deployments (- (var-get active-deployments) u1))
  )
)

;; Read-Only Functions
(define-read-only (get-deployment-info (deployment-id uint))
  (ok (map-get? singleton-registry { deployment-id: deployment-id }))
)

(define-read-only (get-helm-config (deployment-id uint))
  (ok (map-get? helm-configurations { deployment-id: deployment-id }))
)

(define-read-only (get-deployment-metadata (deployment-id uint))
  (ok (map-get? deployment-metadata { deployment-id: deployment-id }))
)

(define-read-only (get-user-deployment-stats (user principal))
  (ok (map-get? user-deployments { user: user }))
)

(define-read-only (get-total-deployments)
  (ok (var-get total-deployments))
)

(define-read-only (get-active-deployments)
  (ok (var-get active-deployments))
)

(define-read-only (is-deployment-enabled)
  (ok (var-get deployment-enabled))
)

(define-read-only (get-global-namespace)
  (ok (var-get global-namespace))
)

(define-read-only (get-execution-info (deployment-id uint) (execution-id uint))
  (ok (map-get? cronjob-executions 
    { deployment-id: deployment-id, execution-id: execution-id }
  ))
)

(define-read-only (is-deployment-active (deployment-id uint))
  (match (map-get? singleton-registry { deployment-id: deployment-id })
    deployment (ok (and (get deployed deployment) 
                       (is-eq (get status deployment) "running")))
    err-deployment-not-found
  )
)

;; Public Functions
(define-public (create-deployment 
  (deployment-id uint)
  (cronjob-command (string-ascii 256))
  (schedule (string-ascii 32))
)
  (let (
    (caller tx-sender)
    (complexity (calculate-chart-complexity max-chart-lines))
  )
    (asserts! (var-get deployment-enabled) err-deployment-failed)
    (asserts! (is-none (map-get? singleton-registry { deployment-id: deployment-id })) 
      err-already-deployed)
    (asserts! (is-valid-schedule schedule) err-invalid-schedule)
    
    (map-set singleton-registry
      { deployment-id: deployment-id }
      {
        owner: caller,
        cronjob-command: cronjob-command,
        schedule: schedule,
        deployed: false,
        deployment-time: stacks-block-height,
        chart-complexity: complexity,
        replicas: u1,
        status: "created"
      }
    )
    
    (map-set helm-configurations
      { deployment-id: deployment-id }
      {
        values-count: u50,
        templates-count: u25,
        dependencies-count: u15,
        total-lines: max-chart-lines,
        namespace: (var-get global-namespace)
      }
    )
    
    (increment-deployment-stats caller complexity)
    (ok deployment-id)
  )
)

(define-public (deploy-singleton (deployment-id uint))
  (let (
    (deployment (unwrap! (map-get? singleton-registry { deployment-id: deployment-id }) 
      err-deployment-not-found))
    (helm-config (unwrap! (map-get? helm-configurations { deployment-id: deployment-id }) 
      err-invalid-config))
  )
    (asserts! (is-eq tx-sender (get owner deployment)) err-unauthorized)
    (asserts! (not (get deployed deployment)) err-already-deployed)
    (asserts! (validate-deployment-config (get total-lines helm-config)) 
      err-invalid-config)
    
    (map-set singleton-registry
      { deployment-id: deployment-id }
      (merge deployment { 
        deployed: true,
        status: "running"
      })
    )
    
    (var-set total-deployments (+ (var-get total-deployments) u1))
    (update-active-count true)
    
    (ok true)
  )
)

(define-public (create-and-deploy
  (deployment-id uint)
  (cronjob-command (string-ascii 256))
  (schedule (string-ascii 32))
)
  (begin
    (try! (create-deployment deployment-id cronjob-command schedule))
    (deploy-singleton deployment-id)
  )
)

(define-public (terminate-deployment (deployment-id uint))
  (let (
    (deployment (unwrap! (map-get? singleton-registry { deployment-id: deployment-id }) 
      err-deployment-not-found))
  )
    (asserts! (is-eq tx-sender (get owner deployment)) err-unauthorized)
    (asserts! (get deployed deployment) err-deployment-not-found)
    
    (map-set singleton-registry
      { deployment-id: deployment-id }
      (merge deployment { 
        deployed: false,
        status: "terminated"
      })
    )
    
    (update-active-count false)
    (ok true)
  )
)

(define-public (update-deployment-metadata
  (deployment-id uint)
  (labels (list 5 (string-ascii 64)))
  (annotations (list 5 (string-ascii 128)))
  (priority uint)
)
  (let (
    (deployment (unwrap! (map-get? singleton-registry { deployment-id: deployment-id }) 
      err-deployment-not-found))
  )
    (asserts! (is-eq tx-sender (get owner deployment)) err-unauthorized)
    
    (map-set deployment-metadata
      { deployment-id: deployment-id }
      {
        labels: labels,
        annotations: annotations,
        resources-allocated: u1000,
        priority: priority
      }
    )
    
    (ok true)
  )
)

(define-public (record-execution
  (deployment-id uint)
  (execution-id uint)
  (duration uint)
)
  (let (
    (deployment (unwrap! (map-get? singleton-registry { deployment-id: deployment-id }) 
      err-deployment-not-found))
  )
    (asserts! (is-eq tx-sender (get owner deployment)) err-unauthorized)
    (asserts! (get deployed deployment) err-deployment-failed)
    
    (map-set cronjob-executions
      { deployment-id: deployment-id, execution-id: execution-id }
      {
        execution-time: stacks-block-height,
        status: "completed",
        duration: duration
      }
    )
    
    (ok true)
  )
)

(define-public (toggle-deployment-system)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set deployment-enabled (not (var-get deployment-enabled)))
    (ok (var-get deployment-enabled))
  )
)

(define-public (set-global-namespace (new-namespace (string-ascii 32)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set global-namespace new-namespace)
    (ok true)
  )
)

(define-public (update-deployment-status 
  (deployment-id uint) 
  (new-status (string-ascii 16))
)
  (let (
    (deployment (unwrap! (map-get? singleton-registry { deployment-id: deployment-id }) 
      err-deployment-not-found))
  )
    (asserts! (is-eq tx-sender (get owner deployment)) err-unauthorized)
    
    (map-set singleton-registry
      { deployment-id: deployment-id }
      (merge deployment { status: new-status })
    )
    
    (ok true)
  )
)
