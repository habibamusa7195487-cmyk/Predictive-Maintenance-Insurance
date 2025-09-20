;; IoT Equipment Monitoring Contract
;; Real-time equipment health monitoring using IoT sensors and predictive analytics
;;
;; This contract manages industrial equipment registration, sensor data collection,
;; health monitoring, and predictive maintenance alert generation.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-threshold (err u103))
(define-constant err-invalid-sensor-value (err u104))
(define-constant err-maintenance-required (err u105))

;; Equipment status constants
(define-constant status-healthy u1)
(define-constant status-warning u2)
(define-constant status-critical u3)
(define-constant status-maintenance u4)

;; Alert severity levels
(define-constant severity-low u1)
(define-constant severity-medium u2)
(define-constant severity-high u3)
(define-constant severity-critical u4)

;; Data Variables
(define-data-var next-equipment-id uint u1)
(define-data-var next-alert-id uint u1)
(define-data-var contract-active bool true)

;; Equipment registry - stores equipment specifications and current status
(define-map equipment-registry
    { equipment-id: uint }
    {
        owner: principal,
        equipment-type: (string-ascii 50),
        model: (string-ascii 50),
        serial-number: (string-ascii 100),
        installation-date: uint,
        location: (string-ascii 100),
        status: uint,
        health-score: uint,
        last-maintenance: uint,
        maintenance-interval: uint
    }
)

;; Sensor thresholds for each equipment type
(define-map sensor-thresholds
    { equipment-id: uint, sensor-type: (string-ascii 20) }
    {
        min-normal: uint,
        max-normal: uint,
        min-warning: uint,
        max-warning: uint,
        min-critical: uint,
        max-critical: uint
    }
)

;; Real-time sensor data storage
(define-map sensor-data
    { equipment-id: uint, sensor-type: (string-ascii 20) }
    {
        current-value: uint,
        timestamp: uint,
        reading-count: uint,
        average-value: uint,
        trend-direction: int  ;; -1 decreasing, 0 stable, 1 increasing
    }
)

;; Equipment health history for trend analysis
(define-map health-history
    { equipment-id: uint, timestamp: uint }
    {
        health-score: uint,
        sensor-readings: (list 10 uint),
        maintenance-prediction: uint,  ;; days until maintenance needed
        failure-risk: uint  ;; 0-100 risk percentage
    }
)

;; Predictive maintenance alerts
(define-map maintenance-alerts
    { alert-id: uint }
    {
        equipment-id: uint,
        alert-type: (string-ascii 50),
        severity: uint,
        message: (string-ascii 200),
        timestamp: uint,
        is-resolved: bool,
        predicted-failure-date: uint,
        recommended-action: (string-ascii 150)
    }
)

;; Equipment owners for access control
(define-map equipment-owners
    { equipment-id: uint }
    { owner: principal }
)

;; Read-only functions

;; Get equipment information by ID
(define-read-only (get-equipment-info (equipment-id uint))
    (map-get? equipment-registry { equipment-id: equipment-id })
)

;; Get current sensor data for equipment
(define-read-only (get-sensor-reading (equipment-id uint) (sensor-type (string-ascii 20)))
    (map-get? sensor-data { equipment-id: equipment-id, sensor-type: sensor-type })
)

;; Get equipment health score
(define-read-only (get-health-score (equipment-id uint))
    (match (map-get? equipment-registry { equipment-id: equipment-id })
        equipment-info (ok (get health-score equipment-info))
        err-not-found
    )
)

;; Get equipment status summary
(define-read-only (get-equipment-status (equipment-id uint))
    (match (map-get? equipment-registry { equipment-id: equipment-id })
        equipment-info {
            equipment-id: equipment-id,
            status: (get status equipment-info),
            health-score: (get health-score equipment-info),
            last-maintenance: (get last-maintenance equipment-info)
        }
        { equipment-id: u0, status: u0, health-score: u0, last-maintenance: u0 }
    )
)

;; Check if maintenance is due
(define-read-only (is-maintenance-due (equipment-id uint))
    (match (map-get? equipment-registry { equipment-id: equipment-id })
        equipment-info
            (let ((days-since-maintenance (/ (- stacks-block-height (get last-maintenance equipment-info)) u144)))
                (>= days-since-maintenance (get maintenance-interval equipment-info))
            )
        false
    )
)

;; Get alert information
(define-read-only (get-alert-info (alert-id uint))
    (map-get? maintenance-alerts { alert-id: alert-id })
)

;; Public functions

;; Register new equipment
(define-public (register-equipment 
    (equipment-type (string-ascii 50))
    (model (string-ascii 50))
    (serial-number (string-ascii 100))
    (location (string-ascii 100))
    (maintenance-interval uint)
)
    (let ((equipment-id (var-get next-equipment-id)))
        (asserts! (var-get contract-active) (err u999))
        (map-set equipment-registry
            { equipment-id: equipment-id }
            {
                owner: tx-sender,
                equipment-type: equipment-type,
                model: model,
                serial-number: serial-number,
                installation-date: stacks-block-height,
                location: location,
                status: status-healthy,
                health-score: u100,
                last-maintenance: stacks-block-height,
                maintenance-interval: maintenance-interval
            }
        )
        (map-set equipment-owners { equipment-id: equipment-id } { owner: tx-sender })
        (var-set next-equipment-id (+ equipment-id u1))
        (print { event: "equipment-registered", equipment-id: equipment-id, owner: tx-sender })
        (ok equipment-id)
    )
)

;; Set sensor thresholds for equipment
(define-public (set-sensor-thresholds 
    (equipment-id uint)
    (sensor-type (string-ascii 20))
    (min-normal uint)
    (max-normal uint)
    (min-warning uint)
    (max-warning uint)
    (min-critical uint)
    (max-critical uint)
)
    (let ((equipment-owner (unwrap! (map-get? equipment-owners { equipment-id: equipment-id }) err-not-found)))
        (asserts! (is-eq tx-sender (get owner equipment-owner)) err-owner-only)
        (asserts! (and (<= min-normal max-normal) (<= min-warning max-warning) (<= min-critical max-critical)) err-invalid-threshold)
        (map-set sensor-thresholds
            { equipment-id: equipment-id, sensor-type: sensor-type }
            {
                min-normal: min-normal,
                max-normal: max-normal,
                min-warning: min-warning,
                max-warning: max-warning,
                min-critical: min-critical,
                max-critical: max-critical
            }
        )
        (print { event: "thresholds-updated", equipment-id: equipment-id, sensor-type: sensor-type })
        (ok true)
    )
)

;; Update sensor reading and analyze health
(define-public (update-sensor-reading 
    (equipment-id uint)
    (sensor-type (string-ascii 20))
    (sensor-value uint)
)
    (let (
        (equipment-owner (unwrap! (map-get? equipment-owners { equipment-id: equipment-id }) err-not-found))
        (current-data (default-to 
            { current-value: u0, timestamp: u0, reading-count: u0, average-value: u0, trend-direction: 0 }
            (map-get? sensor-data { equipment-id: equipment-id, sensor-type: sensor-type })
        ))
        (new-reading-count (+ (get reading-count current-data) u1))
        (new-average (/ (+ (* (get average-value current-data) (get reading-count current-data)) sensor-value) new-reading-count))
        (trend (if (> sensor-value (get current-value current-data)) 1 (if (< sensor-value (get current-value current-data)) -1 0)))
    )
        (asserts! (is-eq tx-sender (get owner equipment-owner)) err-owner-only)
        (asserts! (> sensor-value u0) err-invalid-sensor-value)
        
        ;; Update sensor data
        (map-set sensor-data
            { equipment-id: equipment-id, sensor-type: sensor-type }
            {
                current-value: sensor-value,
                timestamp: stacks-block-height,
                reading-count: new-reading-count,
                average-value: new-average,
                trend-direction: trend
            }
        )
        
        ;; Analyze and update equipment health
        (try! (analyze-equipment-health equipment-id))
        
        (print { event: "sensor-updated", equipment-id: equipment-id, sensor-type: sensor-type, value: sensor-value })
        (ok true)
    )
)

;; Record maintenance completion
(define-public (record-maintenance-completion (equipment-id uint))
    (let ((equipment-owner (unwrap! (map-get? equipment-owners { equipment-id: equipment-id }) err-not-found)))
        (asserts! (is-eq tx-sender (get owner equipment-owner)) err-owner-only)
        (match (map-get? equipment-registry { equipment-id: equipment-id })
            equipment-info
                (begin
                    (map-set equipment-registry
                        { equipment-id: equipment-id }
                        (merge equipment-info {
                            last-maintenance: stacks-block-height,
                            status: status-healthy,
                            health-score: u100
                        })
                    )
                        (print { event: "maintenance-completed", equipment-id: equipment-id, timestamp: stacks-block-height })
                    (ok true)
                )
            err-not-found
        )
    )
)

;; Resolve maintenance alert
(define-public (resolve-alert (alert-id uint))
    (match (map-get? maintenance-alerts { alert-id: alert-id })
        alert-info
            (let ((equipment-owner (unwrap! (map-get? equipment-owners { equipment-id: (get equipment-id alert-info) }) err-not-found)))
                (asserts! (is-eq tx-sender (get owner equipment-owner)) err-owner-only)
                (map-set maintenance-alerts
                    { alert-id: alert-id }
                    (merge alert-info { is-resolved: true })
                )
                (print { event: "alert-resolved", alert-id: alert-id })
                (ok true)
            )
        err-not-found
    )
)

;; Private functions

;; Analyze equipment health and generate alerts if needed
(define-private (analyze-equipment-health (equipment-id uint))
    (let (
        (equipment-info (unwrap! (map-get? equipment-registry { equipment-id: equipment-id }) err-not-found))
        (vibration-data (map-get? sensor-data { equipment-id: equipment-id, sensor-type: "vibration" }))
        (temperature-data (map-get? sensor-data { equipment-id: equipment-id, sensor-type: "temperature" }))
        (pressure-data (map-get? sensor-data { equipment-id: equipment-id, sensor-type: "pressure" }))
    )
        ;; Calculate overall health score based on sensor readings
        (let ((health-score (calculate-health-score vibration-data temperature-data pressure-data)))
            ;; Update equipment health score
            (map-set equipment-registry
                { equipment-id: equipment-id }
                (merge equipment-info { 
                    health-score: health-score,
                    status: (if (>= health-score u80) status-healthy
                           (if (>= health-score u60) status-warning
                           (if (>= health-score u30) status-critical status-maintenance)))
                })
            )
            
            ;; Generate alert if health score is concerning
            (if (< health-score u60)
                (begin
                    (unwrap-panic (generate-maintenance-alert equipment-id health-score))
                    (ok true)
                )
                (ok true)
            )
        )
    )
)

;; Calculate health score based on multiple sensor readings
(define-private (calculate-health-score 
    (vibration-data (optional { current-value: uint, timestamp: uint, reading-count: uint, average-value: uint, trend-direction: int }))
    (temperature-data (optional { current-value: uint, timestamp: uint, reading-count: uint, average-value: uint, trend-direction: int }))
    (pressure-data (optional { current-value: uint, timestamp: uint, reading-count: uint, average-value: uint, trend-direction: int }))
)
    ;; Simple health score calculation - in production this would use more sophisticated algorithms
    (let (
        (vibration-score (match vibration-data
            data (if (<= (get current-value data) u50) u100 (if (<= (get current-value data) u100) u75 u25))
            u50
        ))
        (temperature-score (match temperature-data
            data (if (<= (get current-value data) u80) u100 (if (<= (get current-value data) u120) u75 u25))
            u50
        ))
        (pressure-score (match pressure-data
            data (if (and (>= (get current-value data) u20) (<= (get current-value data) u100)) u100 u25)
            u50
        ))
    )
        ;; Average the scores
        (/ (+ vibration-score temperature-score pressure-score) u3)
    )
)

;; Generate maintenance alert
(define-private (generate-maintenance-alert (equipment-id uint) (health-score uint))
    (let (
        (alert-id (var-get next-alert-id))
        (severity (if (< health-score u30) severity-critical 
                 (if (< health-score u50) severity-high severity-medium)))
        (predicted-failure-days (if (< health-score u30) u7 (if (< health-score u50) u30 u60)))
    )
        (map-set maintenance-alerts
            { alert-id: alert-id }
            {
                equipment-id: equipment-id,
                alert-type: "predictive-maintenance",
                severity: severity,
                message: "Equipment health score indicates maintenance required",
                timestamp: stacks-block-height,
                is-resolved: false,
                predicted-failure-date: (+ stacks-block-height (* predicted-failure-days u144)),
                recommended-action: "Schedule immediate maintenance inspection"
            }
        )
        (var-set next-alert-id (+ alert-id u1))
        (print { event: "alert-generated", alert-id: alert-id, equipment-id: equipment-id, severity: severity })
        (ok alert-id)
    )
)
