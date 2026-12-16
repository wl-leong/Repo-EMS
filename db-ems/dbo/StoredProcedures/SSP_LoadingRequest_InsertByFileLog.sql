-- =============================================
-- Author:		ZY Wong
-- Create date: 2024-05-13
-- Used By:		EMS -> LR Module -> Import LR
-- Description : Process lr from dump to lrHeader, lrLineItem, lrContainer with status 7238 (Pre-Draft)

-- History: * Put the latest change on the top
-- DATE			VERSION #	NAME		DESCRIPTION
-- 2026-12-14	12.0		ZY Wong		Standardize errorMessage handling, Change default status to 7238 (Pre-Draft), return summary per container for confirmation
-- 2025-08-13	11.0		ZY Wong		Remove cartonMaterial, cartonQty
-- 2025-06-05	10.2		ZY Wong		Remove validation for cartonMaterial exists in system, only check for empty if any of cartonMaterial/cartonQty/qtyPerCarton passed in
-- 2025-05-28	10.1		ZY Wong		Add poDetailsId, Add validation if pod empty
-- 2025-05-27	10.0		WL Leong	Get the portId from import file, add cartonMaterial, cartonQty, qtyPerCarton 
-- 2025-05-02	9.0			ZY Wong		Remove pass notes into lrHeader.lrNote, pass notes into lrContainer.notes, add validation check same container seq have more than 1 notes
-- 2025-04-29	8.0			ZY Wong		Add validation check open lr qty
-- 2025-03-24	7.0			ZY Wong		Add lrNote for lrHeader, remove pass in notes for lrLineItem and lrContainer
-- 2025-03-11	6.0			ZY Wong		Add validation check invalid pod, use portId value for [shipToId] column
-- 2025-01-02	5.0			WL Leong	Denormalise lrLineItem to lrContainer
-- 2024-06-19	4.0			ZY Wong		Add latest column
-- 2024-06-04	3.0			ZY Wong		Allow different shipTo but with same pod
-- 2024-05-16	2.0			WL Leong	Add cargo ready date = 2 days before earlyshipdate
-- 2024-05-13	1.0			ZY Wong		Initial
-- ==========================================================================================
-- EXEC [SSP_LoadingRequest_InsertByFileLog] 11, '20250528073131_LR-Template-2025-05-28-03-46-13-211.xlsx', 1
CREATE PROCEDURE [dbo].[SSP_LoadingRequest_InsertByFileLog]
@companyId INT,
@fileLoaded VARCHAR(150),
@userId INT
AS
BEGIN
SET DATEFORMAT YMD;
SET XACT_ABORT ON;
SET NOCOUNT ON;

	BEGIN TRY	
	/** 1 file = 1 LR , multiple container seq is allowed **/

		--DECLARE @companyId INT = 11, @fileLoaded VARCHAR(150) = '20250528073131_LR-Template-2025-05-28-03-46-13-211.xlsx', @userId INT = '1';	  
 
		DECLARE @errMessage NVARCHAR(MAX);

		DROP TABLE IF EXISTS #tempLR;

		SELECT DISTINCT companyId, poName, customerPo, pod, productName, supplierSku, merchantSku, lrQty, shipDate as lrShipDate, containerType, containerSeq, ISNULL(notes,'') as notes
			, qtyPerCarton, poDetailsId, CAST(0 as BIT) as isPoDetailsFound
		INTO #tempLR
		FROM temp_lrLog
		WHERE fileLoaded = @fileLoaded
			AND companyId = @companyId
			AND ISNULL(poName,'') <> ''

		IF NOT EXISTS (SELECT 1 FROM #tempLR)
		BEGIN
			SET @errMessage = 'No data found in '+ @fileLoaded;
			THROW 60000, @errMessage, 1;
		END

		ALTER TABLE #tempLR ADD poId BIGINT;
		ALTER TABLE #tempLR ADD supplierId INT;
		ALTER TABLE #tempLR ADD shipDate DATE;
		ALTER TABLE #tempLR ADD lateShipDate DATE;
		ALTER TABLE #tempLR ADD portId INT;

		ALTER TABLE #tempLR ADD invId BIGINT;
		ALTER TABLE #tempLR ADD poSupplierSku VARCHAR(50);
		ALTER TABLE #tempLR ADD soLineItemId BIGINT;
		ALTER TABLE #tempLR ADD containerTypeId INT;
		ALTER TABLE #tempLR ADD soHeaderId BIGINT;
		ALTER TABLE #tempLR ADD lrContainerId BIGINT;
						
/*** Start: data validation ***/
			
		-- check empty value
		IF EXISTS (SELECT 1 FROM #tempLR WHERE ISNULL(customerPo,'') = '' 
					OR ISNULL(pod,'') = '' 
					OR ISNULL(supplierSku,'') = '' 
					OR ISNULL(merchantSku,'') = '' 
					OR ISNULL(lrQty,'') = ''
					OR ISNULL(containerType,'') = '' 
					OR ISNULL(containerSeq,'') = '' 
					OR ISNULL(poDetailsId,'') = '')
		BEGIN
			SET @errMessage = (SELECT 'Customer PO/ POD/ Supplier Sku/ Merchant Sku/ Lr Qty/ Container Type/ Container Seq/ PO Details ID are compulsory.');
			THROW 60000, @errMessage, 1;
		END

		IF EXISTS (SELECT 1 FROM #tempLR WHERE ISNULL(lrShipDate,'') = '' 
					OR TRY_CONVERT(DATE, lrShipDate) IS NULL)
		BEGIN
			SET @errMessage = 'Invalid Ship Date, not a valid date format.';
			THROW 60000, @errMessage, 1;
		END

		-- check invalid numeric for lrQty, containerSeq
		IF EXISTS (SELECT 1 FROM #tempLR WHERE ISNULL(TRY_CONVERT(INT, lrQty), 0) <= 0 
					OR ISNULL(TRY_CONVERT(INT, containerSeq), 0) <= 0)
		BEGIN
			SET @errMessage = 'Invalid Lr Qty/ Container Seq, not a positive integer value.';
			THROW 60000, @errMessage, 1;
		END

		-- check invalid numeric for qtyPerCarton (if applicable)
		IF EXISTS (SELECT 1 FROM #tempLR WHERE LEN(qtyPerCarton) > 0 
					AND ISNULL(TRY_CONVERT(INT, qtyPerCarton), 0) <= 0)
		BEGIN
			SET @errMessage = 'Invalid Qty Per Carton, not a positive integer value.';
			THROW 60000, @errMessage, 1;
		END

		UPDATE #tempLR SET
			qtyPerCarton = NULL
		WHERE ISNULL(qtyPerCarton,'') = ''

		-- check invalid poDetailsId format
		IF EXISTS (SELECT 1 FROM #tempLR WHERE ISNULL(TRY_CONVERT(BIGINT, poDetailsId), 0) <= 0)
		BEGIN
			SET @errMessage = 'Invalid PO Details ID, not a positive integer value.';
			THROW 60000, @errMessage, 1;
		END

		ALTER TABLE #tempLR ALTER COLUMN lrQty INT;
		ALTER TABLE #tempLR ALTER COLUMN containerSeq INT;
		ALTER TABLE #tempLR ALTER COLUMN qtyPerCarton INT NULL;
		ALTER TABLE #tempLR ALTER COLUMN poDetailsId BIGINT;

		UPDATE #tempLR SET
			shipDate = CONVERT(DATE, lrShipDate),
			lateShipDate = DATEADD(DAY, 9, CONVERT(DATE, lrShipDate))

		UPDATE #tempLR SET
			portId = p.portId
		FROM md_port p
		WHERE #tempLR.pod = p.portName

		-- check invalid pod
		IF EXISTS (SELECT 1 FROM #tempLR WHERE portId IS NULL)
		BEGIN
			SET @errMessage = (SELECT 'POD ' + STRING_AGG(CONVERT(NVARCHAR(MAX), pod), ',') + ' not configured in the system.'
								FROM (SELECT DISTINCT pod
										FROM #tempLR
										WHERE portId IS NULL
									)g
								);
			THROW 60000, @errMessage, 1;
		END

		-- check multiple pod
		IF (SELECT COUNT(DISTINCT portId) FROM #tempLR) > 1
		BEGIN
			SET @errMessage = 'Multiple POD is not allowed in 1 LR.';
			THROW 60000, @errMessage, 1;
		END

		-- check expired ship date
		IF EXISTS (SELECT 1 FROM #tempLR WHERE shipDate <= CONVERT(DATE, GETDATE())) 
		BEGIN
			SET @errMessage =   (SELECT 'PO # ' + STRING_AGG(CONVERT(NVARCHAR(MAX), poName), ',')  + ' have expired ship date.'
								FROM (  SELECT DISTINCT poName 
										FROM #tempLR 
										WHERE shipDate <= CONVERT(DATE, GETDATE())
									)g 
								);
			THROW 60000, @errMessage, 1;
		END

		-- check multiple ship date
		IF (SELECT COUNT(DISTINCT shipDate) FROM #tempLR) > 1
		BEGIN
			SET @errMessage =   (SELECT 'PO # ' + STRING_AGG(CONVERT(NVARCHAR(MAX), poName), ',')  + ' have different ship date.'
								FROM (  SELECT DISTINCT poName 
										FROM #tempLR 
									)g 
								);
			THROW 60000, @errMessage, 1;
		END

		UPDATE lr SET
			poId = p.poId,
			supplierId = p.supplierId
		FROM #tempLR lr
			INNER JOIN poHeader p
				ON lr.poName = p.poName
				AND lr.companyId = p.companyId

		-- check invalid PO
		IF EXISTS (SELECT 1 FROM #tempLR WHERE poId IS NULL)
		BEGIN
			SET @errMessage =   (SELECT 'PO # ' + STRING_AGG(CONVERT(NVARCHAR(MAX), poName), ',')  + ' not found in the system.'
								FROM (  SELECT DISTINCT poName 
										FROM #tempLR 
										WHERE poId IS NULL
									)g 
								);
			THROW 60000, @errMessage, 1;
		END  
		
		-- check multiple supplier
		IF (SELECT COUNT(DISTINCT supplierId) FROM #tempLR) > 1
		BEGIN
			SET @errMessage = 'PO # from file uploaded have more than ONE supplier.';
			THROW 60000, @errMessage, 1;
		END		
			  
		UPDATE lr SET
			invId = pli.invId,
			poSupplierSku = pli.supplierSku,
			soLineItemId = pli.soLineItemId,
			isPoDetailsFound = 1
		FROM #tempLR lr
			INNER JOIN poLineItem pli 
				ON lr.poId = pli.poId
				AND lr.poDetailsId = pli.poDetailsId

		-- check invalid poDetailsId
		IF EXISTS (SELECT 1 FROM #tempLR WHERE isPoDetailsFound = 0)
		BEGIN
			SET @errMessage =   (SELECT 'PO Details Id ' + STRING_AGG(CONVERT(NVARCHAR(MAX), poDetailsId), ',')  + ' not found in the system.'
								FROM (  SELECT DISTINCT poDetailsId 
										FROM #tempLR 
										WHERE isPoDetailsFound = 0
									)g 
								);
			THROW 60000, @errMessage, 1;
		END
			
		-- check unmatched supplier sku
		IF EXISTS (SELECT 1 FROM #tempLR WHERE supplierSku <> ISNULL(poSupplierSku,''))
		BEGIN 
			SET @errMessage = (SELECT STRING_AGG(CONVERT(NVARCHAR(MAX), 'Supplier Sku ' + supplierSku + ' (Po Details Id: ' + CAST(poDetailsId as VARCHAR) + ') un-matched with Supplier Sku ' + poSupplierSku + ' in the system.'), ' ')
									FROM (SELECT DISTINCT poDetailsId, supplierSku, ISNULL(poSupplierSku,'') as poSupplierSku
										FROM #tempLR 
										WHERE supplierSku <> ISNULL(poSupplierSku,''))g
								);
			THROW 60000, @errMessage, 1;
		END

		-- check open lr qty
		DROP TABLE IF EXISTS #checkLrQty;

		SELECT poId, poDetailsId, poName, supplierSku, SUM(lrQty) as newLrQty
		INTO #checkLrQty
		FROM #tempLR
		GROUP BY poId, poDetailsId, poName, supplierSku

		ALTER TABLE #checkLrQty ADD openLrQty INT;

		UPDATE clr SET
			openLrQty = pli.qty - pli.lrQty
		FROM #checkLrQty clr
			INNER JOIN poLineItem pli
				ON clr.poDetailsId = pli.poDetailsId

		IF EXISTS (SELECT 1 FROM #checkLrQty WHERE newLrQty > openLrQty)
		BEGIN
			SET @errMessage =   (SELECT STRING_AGG(CONVERT(NVARCHAR(MAX), errorMsg), ' ')
									FROM ( SELECT poName, 'Supplier Sku ' + STRING_AGG(CONVERT(NVARCHAR(MAX), supplierSku), ',') + ' (' + poName + ') have LR qty more than PO order qty.' as errorMsg
										FROM (SELECT poName, supplierSku 
												FROM #checkLrQty 
												WHERE newLrQty > openLrQty ) h
										GROUP BY poName
									)g
								);
			THROW 60000, @errMessage, 1;
		END

		UPDATE lr SET
			containerTypeId = ct.categoryId
		FROM #tempLR lr
			INNER JOIN md_mastercategory ct
				ON lr.containerType = ct.categoryName
				AND ct.categoryparentId = 3153  -- containerType

		DECLARE @containerTypeList VARCHAR(200) = (SELECT STRING_AGG(CONVERT(NVARCHAR(MAX), categoryName), ', ') FROM md_mastercategory WHERE categoryparentId = 3153);

		-- check invalid container type
		IF EXISTS (SELECT 1 FROM #tempLR WHERE containerTypeId IS NULL)
		BEGIN
			SET @errMessage = 'Invalid Container Type. [' + @containerTypeList + ']';
			THROW 60000, @errMessage, 1;
		END

		-- check multiple container type 
		IF EXISTS (SELECT 1 FROM #tempLR GROUP BY containerSeq HAVING COUNT(DISTINCT containerTypeId) > 1) 
		BEGIN
			SET @errMessage =   (SELECT 'Container Seq ' + STRING_AGG(CONVERT(NVARCHAR(MAX), containerSeq), ',') + ' have more than ONE Container Type.' as errorMsg
									FROM (SELECT containerSeq, COUNT(DISTINCT containerTypeId) as countContainerType 
											FROM #tempLR 
											GROUP BY containerSeq
											HAVING COUNT(DISTINCT containerTypeId) > 1)g
									);
			THROW 60000, @errMessage, 1;				
		END

		-- check same container seq have more than 1 notes
		IF EXISTS (SELECT 1 FROM #tempLR GROUP BY containerSeq HAVING COUNT(DISTINCT notes) > 1) 
		BEGIN
			SET @errMessage =   (SELECT 'Container Seq ' + STRING_AGG(CONVERT(NVARCHAR(MAX), containerSeq), ',') + ' have more than ONE Notes.' as errorMsg
									FROM (SELECT containerSeq, COUNT(DISTINCT notes) as countNotes 
											FROM #tempLR 
											GROUP BY containerSeq
											HAVING COUNT(DISTINCT notes) > 1)g
									);
			THROW 60000, @errMessage, 1;				
		END

		UPDATE lr SET
			soHeaderId = s.soHeaderId
		FROM #tempLR lr
			INNER JOIN soLineItem s
				ON lr.soLineItemId = s.soLineItemId			 

/*** End: data validation ***/

		DECLARE @supplierId INT, @shipDate DATE;

		SELECT TOP 1 @supplierId = supplierId, @shipDate = shipDate 
		FROM #tempLR

		BEGIN TRANSACTION
		
			DROP TABLE IF EXISTS #newLr, #newLrContainer, #newLrItem;

			CREATE TABLE #newLr (lrHeaderId BIGINT, lrName VARCHAR(50));
			CREATE TABLE #newLrContainer (lrHeaderId BIGINT, lrContainerId BIGINT, containerSeq INT);
			CREATE TABLE #newLrItem (lrHeaderId BIGINT, lrDetailsId BIGINT, lrContainerId BIGINT, invId BIGINT, qty INT);
			
			DECLARE @getLRName VARCHAR(50) = '', @tempLRName VARCHAR(50);
			DECLARE @lrHeaderId BIGINT, @newLrName VARCHAR(50);

			EXEC [dbo].[SSP_GetRunningNo] 'LR', @companyId, @getLRName OUTPUT

			IF ISNULL(@getLRName, '') <> ''
			BEGIN
				SET @tempLRName = 'tempLR_' + @getLRName;

				INSERT INTO lrHeader (companyId, supplierId, lrName, lrDate, lrShipDate, lrStatus, enterBy, enterDate)		  
				OUTPUT INSERTED.lrHeaderId, INSERTED.lrName
				INTO #newLr
				SELECT DISTINCT @companyId, @supplierId, @tempLRName as lrName, GETDATE() as lrDate, @shipDate, 7238 as lrStatus, @userId, GETDATE() as enterDate
		
				SELECT @lrHeaderId = lrHeaderId, @newLrName = lrName
				FROM #newLr

				IF @lrHeaderId IS NULL
				BEGIN
					SET @errMessage = '[System Error] LR # encounter creation problem.'; 
					THROW 60000, @errMessage, 1;
				END

				INSERT INTO lrContainer(lrHeaderId, lrName, containerTypeId, containerSeq, portId, earlyShipDate, lateShipDate, notes, cargoReadyDate, containerStatus, enterBy, enterDate)
				OUTPUT INSERTED.lrHeaderId, INSERTED.lrContainerId, INSERTED.containerSeq
				INTO #newLrContainer
				SELECT DISTINCT @lrHeaderId, @newLrName, containerTypeId, containerSeq, portId, shipDate, lateShipDate, notes, DATEADD(Day, -2, shipDate) as cargoReadyDate, 7238 as containerStatus, @userId, GETDATE() as enterDate
				FROM #tempLR

				IF NOT EXISTS (SELECT 1 FROM #newLrContainer)
				BEGIN
					SET @errMessage = '[System Error] LR Container(s) encounter creation problem.'; 
					THROW 60000, @errMessage, 1;
				END
 
				UPDATE #tempLR SET
					lrContainerId = n.lrContainerId
				FROM #newLrContainer n
				WHERE #tempLR.containerSeq = n.containerSeq	   

				INSERT INTO lrLineItem (lrHeaderId, lrName, lrContainerId, soHeaderId, soLineItemId, poId, poDetailsId, supplierSku, invId, qty, confirmQty, itemStatus, enterBy, enterDate, qtyPerCarton)
				OUTPUT INSERTED.lrHeaderId, INSERTED.lrDetailsId, INSERTED.lrContainerId, INSERTED.invId, INSERTED.qty
				INTO #newLrItem
				SELECT @lrHeaderId, @newLrName, lrContainerId, soHeaderId, soLineItemId, poId, poDetailsId, supplierSku, invId, lrQty, 0 as confirmQty, 7238 as itemStatus, @userId, GETDATE() as enterDate, qtyPerCarton
				FROM #tempLR 
					
				IF NOT EXISTS (SELECT 1 FROM #newLrItem)
				BEGIN
					SET @errMessage = '[System Error] LR Item(s) encounter creation problem.'; 
					THROW 60000, @errMessage, 1;
				END

			END
			ELSE
			BEGIN  
				SET @errMessage = '[System Error] LR prefix is not configured.'; 
				THROW 60000, @errMessage, 1;
			END

			DROP TABLE IF EXISTS #lrResult;

			SELECT lr.lrHeaderId, lr.lrName, lc.containerSeq, li.invId, SUM(li.qty) as qty
			INTO #lrResult
			FROM #newLr lr
				INNER JOIN #newLrContainer lc
					ON lr.lrHeaderId = lc.lrHeaderId
				INNER JOIN #newLrItem li
					ON lc.lrContainerId = li.lrContainerId
			GROUP BY lr.lrHeaderId, lr.lrName, lc.containerSeq, li.invId

			ALTER TABLE #lrResult ADD cbm NUMERIC(14,5);
			ALTER TABLE #lrResult ADD grossWeight NUMERIC(14,2);
			ALTER TABLE #lrResult ADD netWeight NUMERIC(14,2);

			UPDATE #lrResult SET
				cbm = inv.cbm,
				grossWeight = inv.grossWeight,
				netWeight = inv.netWeight
			FROM md_inventory inv
			WHERE #lrResult.invId = inv.invId

			DROP TABLE IF EXISTS  #lrResultSummary;

			SELECT lrHeaderId, lrName, containerSeq, SUM(qty) as ttlQty, CONVERT(NUMERIC(18,3), SUM(cbm * qty)) as ttlM3, SUM(grossWeight * qty) as ttlGrossWeight, SUM(netWeight * qty) as ttlNetWeight, 0 as totalRecord
			INTO #lrResultSummary
			FROM #lrResult
			GROUP BY lrHeaderId, lrName, containerSeq

			IF NOT EXISTS (SELECT 1 FROM #lrResultSummary)
			BEGIN
				SET @errMessage = '[System Error] LR confirmation summary not found.';
				THROW 60000, @errMessage, 1;
			END

			UPDATE #lrResultSummary SET
				totalRecord = totalrow
			FROM (SELECT COUNT(*) as totalrow FROM #lrResultSummary) g

			DELETE FROM temp_lrLog WHERE fileLoaded = @fileLoaded AND companyId = @companyId;

		COMMIT TRANSACTION

		SELECT lrHeaderId, lrName, containerSeq, ttlQty, ttlM3, ttlGrossWeight, ttlNetWeight, ROW_NUMBER() OVER(ORDER BY lrName, containerSeq) as rowNo, totalRecord
		FROM #lrResultSummary
		ORDER BY lrName, containerSeq
							
		RETURN 0
	END TRY

	BEGIN CATCH
		IF (@@TRANCOUNT > 0)
		BEGIN
			ROLLBACK TRANSACTION 
		END 

		DELETE FROM temp_lrLog WHERE fileLoaded = @fileLoaded AND companyId = @companyId;

		IF @errMessage IS NULL
			SET @errMessage = ERROR_MESSAGE();

		SELECT '_FAILURE_' as status, @errMessage as returnMessage

		RETURN -1
	END CATCH
END

GO