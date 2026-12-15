-- =============================================
-- Author:		ZY Wong
-- Create date: 2026-12-14
-- Used By:	    EMS -> LR Module -> Import LR
-- Description: If @isConfirm = 1, update lrStatus from Pre-Draft to Draft, update related poLineItem lrQty
--				If @isConfirm = 0, delete lr records
--
-- History: * Put the latest change on the top
-- DATE			VERSION #	NAME		DESCRIPTION
-- 2026-12-14	1.0			ZY Wong 	Initial
-- ==========================================================================================
-- EXEC [SSP_LoadingRequest_InsertByFileLogConfirmation] 10444, 1, 1
CREATE PROCEDURE [dbo].[SSP_LoadingRequest_InsertByFileLogConfirmation]
@lrHeaderId BIGINT,
@userId INT,
@isConfirm BIT
AS
BEGIN
SET NOCOUNT ON;
SET XACT_ABORT ON;

	BEGIN TRY

		DECLARE @errMessage NVARCHAR(MAX);
		DECLARE @returnMessage NVARCHAR(MAX);

		IF @lrHeaderId IS NULL
		BEGIN
			SET @errMessage = '[System Error] Parameter @lrHeaderId is required.';
			THROW 60000, @errMessage, 1;
		END

		IF @userId IS NULL
		BEGIN
			SET @errMessage = '[System Error] Parameter @userId is required.';
			THROW 60000, @errMessage, 1;
		END

		IF @isConfirm IS NULL
		BEGIN
			SET @errMessage = '[System Error] Parameter @isConfirm is required.';
			THROW 60000, @errMessage, 1;
		END

		DROP TABLE IF EXISTS #lrResult, #lrItem;

		CREATE TABLE #lrResult (lrHeaderId BIGINT, lrName VARCHAR(50));
		CREATE TABLE #lrItem (lrDetailsId BIGINT, poDetailsId BIGINT, qty INT);
		
		BEGIN TRANSACTION

			IF NOT EXISTS (SELECT 1 FROM lrHeader WITH (UPDLOCK, HOLDLOCK) WHERE lrHeaderId = @lrHeaderId AND lrStatus = 7238)
			BEGIN
				SET @errMessage = '[System Error] Lr Header Id ' + CAST(@lrHeaderId as VARCHAR) + ' with status [Pre-Draft] not found in the system.';
				THROW 60000, @errMessage, 1;
			END

			IF @isConfirm = 1
			BEGIN
				UPDATE lrHeader SET
					lrStatus = 2132 -- Draft
				OUTPUT INSERTED.lrHeaderId, INSERTED.lrName
				INTO #lrResult
				WHERE lrHeaderId = @lrHeaderId

				UPDATE lrLineItem SET
					itemStatus = 2132 -- Draft
				OUTPUT INSERTED.lrDetailsId, INSERTED.poDetailsId, INSERTED.qty
				INTO #lrItem
				WHERE lrHeaderId = @lrHeaderId

				UPDATE lrContainer SET
					containerStatus = 2132 -- Draft
				WHERE lrHeaderId = @lrHeaderId

				-- update poLineItem.lrQty
				UPDATE pl SET
					lrQty = pl.lrQty + l.qty,
					updateBy = @userId,
					updateDate = GETDATE()
				FROM poLineItem pl
					INNER JOIN (SELECT poDetailsId, SUM(qty) as qty FROM #lrItem GROUP BY poDetailsId) l
						ON pl.poDetailsId = l.poDetailsId

				SET @returnMessage = (SELECT STRING_AGG(CONVERT(VARCHAR(MAX), 'LR # ' + lrName + ' created successfully.'), CHAR(13) + CHAR(10))
										FROM #lrResult);

			END
			ELSE
			BEGIN
				DELETE FROM lrContainer
				WHERE lrHeaderId = @lrHeaderId

				DELETE FROM lrLineItem
				WHERE lrHeaderId = @lrHeaderId

				DELETE FROM lrHeader
				OUTPUT DELETED.lrHeaderId, DELETED.lrName
				INTO #lrResult
				WHERE lrHeaderId = @lrHeaderId

				SET @returnMessage = (SELECT STRING_AGG(CONVERT(VARCHAR(MAX), 'LR # ' + lrName + ' deleted successfully.'), CHAR(13) + CHAR(10))
										FROM #lrResult);

			END

		COMMIT TRANSACTION

		SELECT '_SUCCESS_' as status, ISNULL(@returnMessage,'') as returnMessage

		RETURN 0

	END TRY

	BEGIN CATCH

		IF (@@TRANCOUNT > 0)
		BEGIN
			ROLLBACK TRANSACTION 
		END 
 
        IF @errMessage IS NULL
		    SET @errMessage = ERROR_MESSAGE();

		SELECT '_FAILURE_' as status, @errMessage as returnMessage

		RETURN -1

	END CATCH
END

GO