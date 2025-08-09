;; LicenseLayer - A decentralized intellectual property licensing platform
;; Built on Stacks blockchain using Clarity language

;; Define contract data storage

;; Intellectual property asset details
(define-map ip-assets
    { asset-id: uint }
    {
        creator: principal,
        asset-name: (string-utf8 100),
        asset-description: (string-utf8 500),
        content-fingerprint: (buff 32),
        mint-timestamp: uint,
        licensing-fee: uint,
        validity-period-days: uint,
        availability-status: bool
    }
)

;; Revenue distribution configuration
(define-map revenue-shares
    { asset-id: uint, stakeholder: principal }
    { share-percentage: uint }  ;; Percentage stored as basis points (1% = 100)
)

;; Issued licensing agreements
(define-map licensing-agreements
    { asset-id: uint, licensee: principal }
    {
        expiry-timestamp: uint,
        agreement-category: (string-utf8 20),
        fee-paid: uint
    }
)

;; Asset tracking counter
(define-data-var total-assets uint u0)

;; Error codes
(define-constant ERR-UNAUTHORIZED-ACCESS u1)
(define-constant ERR-DUPLICATE-ENTRY u2)
(define-constant ERR-RESOURCE-NOT-FOUND u3)
(define-constant ERR-INVALID-PARAMETERS u4)
(define-constant ERR-ASSET-UNAVAILABLE u5)
(define-constant ERR-PAYMENT-FAILED u6)
(define-constant ERR-INVALID-SHARE-CONFIG u7)
(define-constant ERR-ZERO-FEE-NOT-ALLOWED u8)
(define-constant ERR-ZERO-PERIOD-NOT-ALLOWED u9)
(define-constant ERR-INVALID-ASSET-ID u10)
(define-constant ERR-INVALID-STAKEHOLDER u11)

;; Read-only functions

(define-read-only (get-asset-info (asset-id uint))
    (match (map-get? ip-assets { asset-id: asset-id })
        asset-info (ok asset-info)
        (err ERR-RESOURCE-NOT-FOUND)
    )
)

(define-read-only (get-agreement-info (asset-id uint) (licensee principal))
    (match (map-get? licensing-agreements { asset-id: asset-id, licensee: licensee })
        agreement (ok agreement)
        (err ERR-RESOURCE-NOT-FOUND)
    )
)

(define-read-only (get-revenue-share (asset-id uint) (stakeholder principal))
    (match (map-get? revenue-shares { asset-id: asset-id, stakeholder: stakeholder })
        share-info (ok share-info)
        (err ERR-RESOURCE-NOT-FOUND)
    )
)

(define-read-only (check-agreement-validity (asset-id uint) (licensee principal))
    (match (map-get? licensing-agreements { asset-id: asset-id, licensee: licensee })
        agreement (< block-height (get expiry-timestamp agreement))
        false
    )
)

(define-read-only (get-platform-asset-count)
    (var-get total-assets)
)

;; Validation helpers
(define-read-only (validate-asset-id (asset-id uint))
    (and 
        (>= asset-id u1)
        (<= asset-id (var-get total-assets))
    )
)

;; Public functions

;; Register new intellectual property asset
(define-public (mint-ip-asset 
    (asset-name (string-utf8 100)) 
    (asset-description (string-utf8 500)) 
    (content-fingerprint (buff 32))
    (licensing-fee uint)
    (validity-period-days uint))
    
    (let 
        ((asset-id (+ (var-get total-assets) u1)))
        
        ;; Validate inputs
        (asserts! (> licensing-fee u0) (err ERR-ZERO-FEE-NOT-ALLOWED))
        (asserts! (> validity-period-days u0) (err ERR-ZERO-PERIOD-NOT-ALLOWED))
        
        ;; Store asset details with validated inputs
        (map-set ip-assets 
            { asset-id: asset-id }
            {
                creator: tx-sender,
                asset-name: asset-name,
                asset-description: asset-description,
                content-fingerprint: content-fingerprint,
                mint-timestamp: block-height,
                licensing-fee: licensing-fee,
                validity-period-days: validity-period-days,
                availability-status: true
            }
        )
        
        ;; Set default revenue share (100% to creator)
        (map-set revenue-shares
            { asset-id: asset-id, stakeholder: tx-sender }
            { share-percentage: u10000 }  ;; 100% in basis points
        )
        
        ;; Increment counter
        (var-set total-assets asset-id)
        
        ;; Return the asset ID
        (ok asset-id)
    )
)

;; Configure revenue distribution for stakeholders
(define-public (configure-revenue-share (asset-id uint) (stakeholder principal) (share-percentage uint))
    (begin
        ;; Validate asset-id
        (asserts! (validate-asset-id asset-id) (err ERR-INVALID-ASSET-ID))
        
        ;; Validate stakeholder is not null
        (asserts! (not (is-eq stakeholder 'SP000000000000000000002Q6VF78)) (err ERR-INVALID-STAKEHOLDER))
        
        (let 
            ((asset-info (unwrap! (map-get? ip-assets { asset-id: asset-id }) (err ERR-RESOURCE-NOT-FOUND))))
            
            ;; Check authorization (only creator can configure shares)
            (asserts! (is-eq tx-sender (get creator asset-info)) (err ERR-UNAUTHORIZED-ACCESS))
            
            ;; Validate percentage (must be between 0 and 10000 basis points)
            (asserts! (<= share-percentage u10000) (err ERR-INVALID-SHARE-CONFIG))
            
            ;; Set revenue share with validated inputs
            (map-set revenue-shares
                { asset-id: asset-id, stakeholder: stakeholder }
                { share-percentage: share-percentage }
            )
            
            (ok true)
        )
    )
)

;; Acquire licensing rights for an IP asset
(define-public (acquire-license (asset-id uint) (agreement-category (string-utf8 20)))
    (begin
        ;; Validate asset-id
        (asserts! (validate-asset-id asset-id) (err ERR-INVALID-ASSET-ID))
        
        (let 
            ((asset-info (unwrap! (map-get? ip-assets { asset-id: asset-id }) (err ERR-RESOURCE-NOT-FOUND)))
             (fee-amount (get licensing-fee asset-info))
             (period-days (get validity-period-days asset-info))
             (asset-creator (get creator asset-info))
             (is-available (get availability-status asset-info))
             (expiry-height (+ block-height (* period-days u144))))  ;; ~144 blocks per day
            
            ;; Check that asset is available for licensing
            (asserts! is-available (err ERR-ASSET-UNAVAILABLE))
            
            ;; Record the licensing agreement with validated inputs
            (map-set licensing-agreements 
                { asset-id: asset-id, licensee: tx-sender }
                {
                    expiry-timestamp: expiry-height,
                    agreement-category: agreement-category,
                    fee-paid: fee-amount
                }
            )
            
            ;; Transfer STX payment from licensee to asset creator
            (unwrap! (stx-transfer? fee-amount tx-sender asset-creator) (err ERR-PAYMENT-FAILED))
            
            (ok true)
        )
    )
)

;; Process revenue distribution for stakeholders
(define-public (process-revenue-distribution (asset-id uint) (distribution-amount uint))
    (begin
        ;; Validate asset-id
        (asserts! (validate-asset-id asset-id) (err ERR-INVALID-ASSET-ID))
        
        (let 
            ((asset-info (unwrap! (map-get? ip-assets { asset-id: asset-id }) (err ERR-RESOURCE-NOT-FOUND))))
            
            ;; Check authorization (only creator can process distributions)
            (asserts! (is-eq tx-sender (get creator asset-info)) (err ERR-UNAUTHORIZED-ACCESS))
            
            ;; Implementation would involve iterating through revenue shares and transferring 
            ;; proportional amounts to each stakeholder. However, Clarity doesn't support loops,
            ;; so this would need to be implemented with multiple individual transfers.
            ;; This is a simplified placeholder.
            
            (ok true)
        )
    )
)

;; Modify asset configuration
(define-public (modify-asset-config 
    (asset-id uint) 
    (asset-name (string-utf8 100)) 
    (asset-description (string-utf8 500))
    (licensing-fee uint)
    (validity-period-days uint)
    (availability-status bool))
    
    (begin
        ;; Validate asset-id
        (asserts! (validate-asset-id asset-id) (err ERR-INVALID-ASSET-ID))
        
        ;; Validate other inputs
        (asserts! (> licensing-fee u0) (err ERR-ZERO-FEE-NOT-ALLOWED))
        (asserts! (> validity-period-days u0) (err ERR-ZERO-PERIOD-NOT-ALLOWED))
        
        (let 
            ((asset-info (unwrap! (map-get? ip-assets { asset-id: asset-id }) (err ERR-RESOURCE-NOT-FOUND))))
            
            ;; Check authorization (only creator can modify)
            (asserts! (is-eq tx-sender (get creator asset-info)) (err ERR-UNAUTHORIZED-ACCESS))
            
            ;; Update asset configuration with validated inputs
            (map-set ip-assets 
                { asset-id: asset-id }
                (merge asset-info 
                    {
                        asset-name: asset-name,
                        asset-description: asset-description,
                        licensing-fee: licensing-fee,
                        validity-period-days: validity-period-days,
                        availability-status: availability-status
                    }
                )
            )
            
            (ok true)
        )
    )
)

;; Transfer asset ownership to new creator
(define-public (transfer-asset-ownership (asset-id uint) (new-creator principal))
    (begin
        ;; Validate asset-id
        (asserts! (validate-asset-id asset-id) (err ERR-INVALID-ASSET-ID))
        
        ;; Validate new creator is not null
        (asserts! (not (is-eq new-creator 'SP000000000000000000002Q6VF78)) (err ERR-INVALID-STAKEHOLDER))
        
        (let 
            ((asset-info (unwrap! (map-get? ip-assets { asset-id: asset-id }) (err ERR-RESOURCE-NOT-FOUND))))
            
            ;; Check authorization (only current creator can transfer)
            (asserts! (is-eq tx-sender (get creator asset-info)) (err ERR-UNAUTHORIZED-ACCESS))
            
            ;; Update creator with validated inputs
            (map-set ip-assets 
                { asset-id: asset-id }
                (merge asset-info { creator: new-creator })
            )
            
            (ok true)
        )
    )
)