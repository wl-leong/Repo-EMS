-- =============================================
-- Author:		ZY Wong
-- Create date: 2026-09-10
-- Description:	Select list of packaging material based on customer sku, including product qty
--				and the product qty : units per packaging material ratio
-- Used By:		EMS -> Customer Module -> Edit Customer Sku -> Packaging Material Listing

-- History: * Put the latest change on the top
-- DATE			VERSION #	NAME		DESCRIPTION
-- 2026-11-22	1.1			WL Leong	Add productQty and ratio (productQty : unitsPerPackagingMaterial) column
-- 2026-09-10	1.0			ZY Wong		Initial version
-- =============================================
-- EXEC [SSP_CustomerSku_SelectPackagingMaterial] 11, 595
CREATE PROCEDURE [dbo].[SSP_CustomerSku_SelectPackagingMaterial]
@companyId INT,
@customerSkuId INT
AS
BEGIN
SET NOCOUNT ON;
SET XACT_ABORT ON;

		--DECLARE @companyId INT = 6, @customerSkuId INT = 712;

		DROP TABLE IF EXISTS #packaging;

		SELECT customerSkuPackagingMaterialId, customerSkuId, productQty, packagingMaterialInvId, unitsPerpackagingMaterial
		INTO #packaging
		FROM md_CustomerSkuPackagingMaterial
		WHERE customerSkuId = @customerSkuId
			AND statusFlag = 1

 
		ALTER TABLE #packaging ADD packagingMaterial VARCHAR(255);
		ALTER TABLE #packaging ADD packagingSubCategoryId INT;
		ALTER TABLE #packaging ADD packagingTypeId INT;
		ALTER TABLE #packaging ADD packagingSubCategory VARCHAR(255);
		ALTER TABLE #packaging ADD packagingInventory VARCHAR(255);
		ALTER TABLE #packaging ADD totalRecord INT;

		UPDATE pm SET
			packagingMaterial = inv.productName,
			packagingSubCategoryId = inv.productSubCategory,
			packagingTypeId = inv.productType
		FROM #packaging pm
			INNER JOIN md_Inventory inv
				ON pm.packagingMaterialInvId = inv.invId
		WHERE inv.companyId = @companyId
			AND inv.status = 1

		UPDATE pm SET
			packagingSubCategory = psc.prodCategoryName
		FROM #packaging pm
			INNER JOIN md_InventoryCategory psc
				ON pm.packagingSubCategoryId = psc.prodCategoryId

		UPDATE pm SET
			packagingInventory = pt.inventoryType
		FROM #packaging pm
			INNER JOIN md_InventoryType pt
				ON pm.packagingTypeId = pt.inventoryTypeId

        UPDATE #packaging SET
            totalRecord = totalrow
        FROM (SELECT COUNT(DISTINCT customerSkuPackagingMaterialId) as totalrow FROM #packaging) g

		SELECT customerSkuPackagingMaterialId, customerSkuId, productQty, packagingMaterialInvId, packagingSubCategory, packagingInventory, packagingMaterial, unitsPerpackagingMaterial,
			CAST(productQty as VARCHAR) + ' : '  + CAST(unitsPerPackagingMaterial as VARCHAR) as ratio, totalRecord
		FROM #packaging
		ORDER BY packagingMaterial

END

GO