;; Predictive Claim Processing Contract
;; Automated insurance claims based on predictive maintenance alerts and equipment failure predictions
;;
;; This contract handles insurance policy management, claim validation, automated claim processing,
;; and payout distribution based on IoT sensor data and predictive analytics.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-insufficient-funds (err u203))
(define-constant err-invalid-policy (err u204))
(define-constant err-claim-expired (err u205))
(define-constant err-claim-denied (err u206))
(define-constant err-policy-expired (err u207))
(define-constant err-invalid-amount (err u208))

;; Policy status constants
(define-constant policy-active u1)
(define-constant policy-suspended u2)
(define-constant policy-expired u3)
(define-constant policy-cancelled u4)

;; Claim status constants
(define-constant claim-pending u1)
(define-constant claim-approved u2)
(define-constant claim-denied u3)
(define-constant claim-paid u4)
(define-constant claim-processing u5)

;; Coverage types
(define-constant coverage-basic u1)
(define-constant coverage-comprehensive u2)
(define-constant coverage-premium u3)

;; Data Variables
(define-data-var next-policy-id uint u1)
(define-data-var next-claim-id uint u1)
(define-data-var contract-balance uint u0)
(define-data-var total-claims-paid uint u0)
(define-data-var contract-active bool true)

;; Insurance policies linked to equipment
(define-map insurance-policies
    { policy-id: uint }
    {
        policy-holder: principal,
        equipment-id: uint,
        coverage-type: uint,
        premium-amount: uint,
        coverage-limit: uint,
        deductible: uint,
        start-date: uint,
        end-date: uint,
        status: uint,
        last-premium-payment: uint,
        payment-frequency: uint  ;; blocks between payments
    }
)

;; Claims submitted for processing
(define-map insurance-claims
    { claim-id: uint }
    {
        policy-id: uint,
        claimant: principal,
        equipment-id: uint,
        claim-type: (string-ascii 50),
        claim-amount: uint,
        submission-date: uint,
        status: uint,
        evidence-hash: (string-ascii 64),
        assessment-score: uint,
        payout-amount: uint,
        processing-date: uint,
        denial-reason: (string-ascii 200)
    }
)

;; Equipment risk assessments for claim validation
(define-map risk-assessments
    { equipment-id: uint }
    {
        last-assessment: uint,
        failure-probability: uint,  ;; 0-100 percentage
        maintenance-score: uint,
        claim-history: uint,  ;; number of previous claims
        risk-multiplier: uint  ;; affects premium and claims
    }
)

;; Premium payment history
(define-map premium-payments
    { policy-id: uint, payment-number: uint }
    {
        payment-date: uint,
        amount: uint,
        paid-by: principal,
        late-penalty: uint
    }
)

;; Policy holders for access control
(define-map policy-holders
    { policy-id: uint }
    { holder: principal }
)

;; Equipment policy mapping
(define-map equipment-policies
    { equipment-id: uint }
    { policy-id: uint, active: bool }
)

;; Claim validators (authorized to approve/deny claims)
(define-map claim-validators
    { validator: principal }
    { authorized: bool, claims-processed: uint }
)

;; Read-only functions

;; Get policy information
(define-read-only (get-policy-info (policy-id uint))
    (map-get? insurance-policies { policy-id: policy-id })
)

;; Get claim information
(define-read-only (get-claim-info (claim-id uint))
    (map-get? insurance-claims { claim-id: claim-id })
)

;; Get policy for equipment
(define-read-only (get-equipment-policy (equipment-id uint))
    (match (map-get? equipment-policies { equipment-id: equipment-id })
        policy-mapping (map-get? insurance-policies { policy-id: (get policy-id policy-mapping) })
        none
    )
)

;; Calculate premium based on risk assessment
(define-read-only (calculate-premium (equipment-id uint) (coverage-type uint) (coverage-limit uint))
    (let (
        (risk-data (default-to 
            { last-assessment: u0, failure-probability: u20, maintenance-score: u100, claim-history: u0, risk-multiplier: u100 }
            (map-get? risk-assessments { equipment-id: equipment-id })
        ))
        (base-premium (/ (* coverage-limit u5) u1000))  ;; 0.5% of coverage limit as base
        (risk-adjustment (/ (* base-premium (get risk-multiplier risk-data)) u100))
        (coverage-multiplier (if (is-eq coverage-type coverage-premium) u150
                           (if (is-eq coverage-type coverage-comprehensive) u120 u100)))
    )
        (/ (* risk-adjustment coverage-multiplier) u100)
    )
)

;; Check if policy is valid and active
(define-read-only (is-policy-valid (policy-id uint))
    (match (map-get? insurance-policies { policy-id: policy-id })
        policy (and 
            (is-eq (get status policy) policy-active)
            (> (get end-date policy) stacks-block-height)
            (> (+ (get last-premium-payment policy) (get payment-frequency policy)) stacks-block-height)
        )
        false
    )
)

;; Get contract statistics
(define-read-only (get-contract-stats)
    {
        total-balance: (var-get contract-balance),
        total-claims-paid: (var-get total-claims-paid),
        next-policy-id: (var-get next-policy-id),
        next-claim-id: (var-get next-claim-id)
    }
)

;; Check claim eligibility
(define-read-only (check-claim-eligibility (policy-id uint) (equipment-id uint) (claim-amount uint))
    (match (map-get? insurance-policies { policy-id: policy-id })
        policy
            (let (
                (is-valid (is-policy-valid policy-id))
                (within-limit (<= claim-amount (get coverage-limit policy)))
                (equipment-match (is-eq equipment-id (get equipment-id policy)))
            )
                {
                    eligible: (and is-valid within-limit equipment-match),
                    policy-valid: is-valid,
                    within-coverage-limit: within-limit,
                    equipment-matches: equipment-match
                }
            )
        { eligible: false, policy-valid: false, within-coverage-limit: false, equipment-matches: false }
    )
)

;; Public functions

;; Create new insurance policy
(define-public (create-insurance-policy
    (equipment-id uint)
    (coverage-type uint)
    (coverage-limit uint)
    (deductible uint)
    (policy-duration uint)  ;; in blocks
)
    (let (
        (policy-id (var-get next-policy-id))
        (premium-amount (calculate-premium equipment-id coverage-type coverage-limit))
        (payment-frequency (/ policy-duration u12))  ;; monthly payments
    )
        (asserts! (var-get contract-active) (err u999))
        (asserts! (and (>= coverage-type coverage-basic) (<= coverage-type coverage-premium)) err-invalid-policy)
        (asserts! (and (> coverage-limit u0) (> policy-duration u0)) err-invalid-amount)
        
        ;; Check if equipment already has active policy
        (match (map-get? equipment-policies { equipment-id: equipment-id })
            existing-policy
                (asserts! (not (get active existing-policy)) err-already-exists)
            true  ;; no existing policy, proceed
        )
        
        (map-set insurance-policies
            { policy-id: policy-id }
            {
                policy-holder: tx-sender,
                equipment-id: equipment-id,
                coverage-type: coverage-type,
                premium-amount: premium-amount,
                coverage-limit: coverage-limit,
                deductible: deductible,
                start-date: stacks-block-height,
                end-date: (+ stacks-block-height policy-duration),
                status: policy-active,
                last-premium-payment: stacks-block-height,
                payment-frequency: payment-frequency
            }
        )
        
        (map-set policy-holders { policy-id: policy-id } { holder: tx-sender })
        (map-set equipment-policies { equipment-id: equipment-id } { policy-id: policy-id, active: true })
        
        (var-set next-policy-id (+ policy-id u1))
        (print { event: "policy-created", policy-id: policy-id, holder: tx-sender, equipment-id: equipment-id })
        (ok policy-id)
    )
)

;; Pay premium
(define-public (pay-premium (policy-id uint))
    (let (
        (policy-info (unwrap! (map-get? insurance-policies { policy-id: policy-id }) err-not-found))
        (payment-due (> stacks-block-height (+ (get last-premium-payment policy-info) (get payment-frequency policy-info))))
        (late-penalty (if payment-due (/ (get premium-amount policy-info) u10) u0))  ;; 10% late penalty
        (total-payment (+ (get premium-amount policy-info) late-penalty))
    )
        (asserts! (is-eq tx-sender (get policy-holder policy-info)) err-owner-only)
        (asserts! (is-eq (get status policy-info) policy-active) err-invalid-policy)
        
        ;; In a real implementation, this would handle STX transfer
        ;; For this demo, we'll just update the records
        (map-set insurance-policies
            { policy-id: policy-id }
            (merge policy-info { last-premium-payment: stacks-block-height })
        )
        
        ;; Record payment
        (let ((payment-number (+ (/ (- stacks-block-height (get start-date policy-info)) (get payment-frequency policy-info)) u1)))
            (map-set premium-payments
                { policy-id: policy-id, payment-number: payment-number }
                {
                    payment-date: stacks-block-height,
                    amount: (get premium-amount policy-info),
                    paid-by: tx-sender,
                    late-penalty: late-penalty
                }
            )
        )
        
        (var-set contract-balance (+ (var-get contract-balance) total-payment))
        (print { event: "premium-paid", policy-id: policy-id, amount: total-payment, late-penalty: late-penalty })
        (ok true)
    )
)

;; Submit insurance claim
(define-public (submit-claim
    (policy-id uint)
    (equipment-id uint)
    (claim-type (string-ascii 50))
    (claim-amount uint)
    (evidence-hash (string-ascii 64))
)
    (let (
        (claim-id (var-get next-claim-id))
        (policy-info (unwrap! (map-get? insurance-policies { policy-id: policy-id }) err-not-found))
        (eligibility (check-claim-eligibility policy-id equipment-id claim-amount))
    )
        (asserts! (is-eq tx-sender (get policy-holder policy-info)) err-owner-only)
        (asserts! (get eligible eligibility) err-invalid-policy)
        (asserts! (> claim-amount u0) err-invalid-amount)
        
        (map-set insurance-claims
            { claim-id: claim-id }
            {
                policy-id: policy-id,
                claimant: tx-sender,
                equipment-id: equipment-id,
                claim-type: claim-type,
                claim-amount: claim-amount,
                submission-date: stacks-block-height,
                status: claim-pending,
                evidence-hash: evidence-hash,
                assessment-score: u0,
                payout-amount: u0,
                processing-date: u0,
                denial-reason: ""
            }
        )
        
        (var-set next-claim-id (+ claim-id u1))
        
        ;; Attempt automatic processing based on equipment data
        (try! (auto-process-claim claim-id))
        
        (print { event: "claim-submitted", claim-id: claim-id, policy-id: policy-id, amount: claim-amount })
        (ok claim-id)
    )
)

;; Update risk assessment
(define-public (update-risk-assessment
    (equipment-id uint)
    (failure-probability uint)
    (maintenance-score uint)
)
    (let ((current-assessment (map-get? risk-assessments { equipment-id: equipment-id })))
        ;; In production, this would be restricted to authorized assessors
        (asserts! (and (<= failure-probability u100) (<= maintenance-score u100)) err-invalid-amount)
        
        (match current-assessment
            existing
                (map-set risk-assessments
                    { equipment-id: equipment-id }
                    (merge existing {
                        last-assessment: stacks-block-height,
                        failure-probability: failure-probability,
                        maintenance-score: maintenance-score
                    })
                )
            (map-set risk-assessments
                { equipment-id: equipment-id }
                {
                    last-assessment: stacks-block-height,
                    failure-probability: failure-probability,
                    maintenance-score: maintenance-score,
                    claim-history: u0,
                    risk-multiplier: u100
                }
            )
        )
        
        (print { event: "risk-assessment-updated", equipment-id: equipment-id, failure-probability: failure-probability })
        (ok true)
    )
)

;; Process claim manually (for complex cases)
(define-public (process-claim-manual
    (claim-id uint)
    (approved bool)
    (payout-amount uint)
    (denial-reason (string-ascii 200))
)
    (let (
        (claim-info (unwrap! (map-get? insurance-claims { claim-id: claim-id }) err-not-found))
        (policy-info (unwrap! (map-get? insurance-policies { policy-id: (get policy-id claim-info) }) err-not-found))
        (new-status (if approved claim-approved claim-denied))
    )
        ;; In production, restrict to authorized validators
        (asserts! (is-eq (get status claim-info) claim-pending) err-invalid-policy)
        
        (if approved
            (begin
                (asserts! (<= payout-amount (get claim-amount claim-info)) err-invalid-amount)
                (asserts! (>= payout-amount (get deductible policy-info)) err-invalid-amount)
                (asserts! (>= (var-get contract-balance) payout-amount) err-insufficient-funds)
                
                ;; Process payout
                (var-set contract-balance (- (var-get contract-balance) payout-amount))
                (var-set total-claims-paid (+ (var-get total-claims-paid) payout-amount))
                
                (map-set insurance-claims
                    { claim-id: claim-id }
                    (merge claim-info {
                        status: claim-paid,
                        payout-amount: payout-amount,
                        processing-date: stacks-block-height,
                        denial-reason: ""
                    })
                )
            )
            (map-set insurance-claims
                { claim-id: claim-id }
                (merge claim-info {
                    status: claim-denied,
                    payout-amount: u0,
                    processing-date: stacks-block-height,
                    denial-reason: denial-reason
                })
            )
        )
        
        (print { event: "claim-processed", claim-id: claim-id, approved: approved, payout: payout-amount })
        (ok true)
    )
)

;; Cancel policy
(define-public (cancel-policy (policy-id uint))
    (let ((policy-info (unwrap! (map-get? insurance-policies { policy-id: policy-id }) err-not-found)))
        (asserts! (is-eq tx-sender (get policy-holder policy-info)) err-owner-only)
        
        (map-set insurance-policies
            { policy-id: policy-id }
            (merge policy-info { status: policy-cancelled })
        )
        
        (map-set equipment-policies 
            { equipment-id: (get equipment-id policy-info) } 
            { policy-id: policy-id, active: false }
        )
        
        (print { event: "policy-cancelled", policy-id: policy-id })
        (ok true)
    )
)

;; Private functions

;; Helper function to get maximum of two values
(define-private (max-value (a uint) (b uint))
    (if (>= a b) a b)
)

;; Automatic claim processing based on sensor data and risk assessment
(define-private (auto-process-claim (claim-id uint))
    (let (
        (claim-info (unwrap! (map-get? insurance-claims { claim-id: claim-id }) err-not-found))
        (risk-data (map-get? risk-assessments { equipment-id: (get equipment-id claim-info) }))
    )
        (match risk-data
            assessment
                (let (
                    (auto-approve (and 
                        (> (get failure-probability assessment) u70)  ;; High failure probability
                        (< (get maintenance-score assessment) u50)     ;; Poor maintenance
                        (<= (get claim-amount claim-info) u100000)     ;; Below auto-approval limit
                    ))
                    (payout (if auto-approve
                        (max-value (- (get claim-amount claim-info) u1000) u0)  ;; Automatic deductible
                        u0
                    ))
                )
                    (if auto-approve
                        (begin
                            (asserts! (>= (var-get contract-balance) payout) (ok false))
                            (var-set contract-balance (- (var-get contract-balance) payout))
                            (var-set total-claims-paid (+ (var-get total-claims-paid) payout))
                            
                            (map-set insurance-claims
                                { claim-id: claim-id }
                                (merge claim-info {
                                    status: claim-paid,
                                    assessment-score: (get failure-probability assessment),
                                    payout-amount: payout,
                                    processing-date: stacks-block-height
                                })
                            )
                            (print { event: "claim-auto-approved", claim-id: claim-id, payout: payout })
                            (ok true)
                        )
                        (begin
                            (map-set insurance-claims
                                { claim-id: claim-id }
                                (merge claim-info { status: claim-processing })
                            )
                            (print { event: "claim-manual-review", claim-id: claim-id })
                            (ok false)
                        )
                    )
                )
            (begin
                ;; No risk assessment available, send for manual review
                (map-set insurance-claims
                    { claim-id: claim-id }
                    (merge claim-info { status: claim-processing })
                )
                (ok false)
            )
        )
    )
)
