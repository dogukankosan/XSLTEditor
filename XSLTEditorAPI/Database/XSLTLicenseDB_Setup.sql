/* =====================================================================
   XSLT Editor - License database setup
   Target : SQL Server 2016+
   Usage  : Run in SSMS / sqlcmd. Script is idempotent (safe to re-run).
   Creates: XSLTLicenseDB, schema [lic], tables, stored procedures.
   ===================================================================== */

IF DB_ID(N'XSLTLicenseDB') IS NULL
    CREATE DATABASE XSLTLicenseDB;
GO

USE XSLTLicenseDB;
GO

IF SCHEMA_ID(N'lic') IS NULL
    EXEC (N'CREATE SCHEMA lic AUTHORIZATION dbo;');
GO

/* ---------------------------------------------------------------------
   Licenses: one row per licensed machine (SHA-256 hardware id, 64 hex)
   --------------------------------------------------------------------- */
IF OBJECT_ID(N'lic.Licenses', N'U') IS NULL
BEGIN
    CREATE TABLE lic.Licenses
    (
        Id                INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Licenses PRIMARY KEY,
        HardwareId        VARCHAR(64)       NOT NULL,
        FirmaAdi          NVARCHAR(200)     NOT NULL,
        KayitTarihi       DATETIME2(0)      NOT NULL CONSTRAINT DF_Licenses_KayitTarihi DEFAULT (SYSDATETIME()),
        SonKullanmaTarihi DATETIME2(0)      NULL,      -- NULL = unlimited
        Aktif             BIT               NOT NULL CONSTRAINT DF_Licenses_Aktif DEFAULT (1),
        Aciklama          NVARCHAR(500)     NULL,
        SonKontrolTarihi  DATETIME2(0)      NULL,
        SonKontrolIp      VARCHAR(45)       NULL,
        CONSTRAINT UQ_Licenses_HardwareId UNIQUE (HardwareId)
    );
END
GO

/* ---------------------------------------------------------------------
   CheckLogs: every license request (audit)
   --------------------------------------------------------------------- */
IF OBJECT_ID(N'lic.CheckLogs', N'U') IS NULL
BEGIN
    CREATE TABLE lic.CheckLogs
    (
        Id          BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_CheckLogs PRIMARY KEY,
        HardwareId  VARCHAR(64)          NOT NULL,
        IpAddress   VARCHAR(45)          NULL,
        Gecerli     BIT                  NOT NULL,
        Mesaj       NVARCHAR(250)        NOT NULL,
        CreatedAt   DATETIME2(0)         NOT NULL CONSTRAINT DF_CheckLogs_CreatedAt DEFAULT (SYSDATETIME())
    );

    CREATE INDEX IX_CheckLogs_HardwareId_CreatedAt ON lic.CheckLogs (HardwareId, CreatedAt DESC);
END
GO

/* ---------------------------------------------------------------------
   usp_CheckLicense: called by API (GET /api/license/check)
   Returns: Gecerli, Mesaj, FirmaAdi, KayitTarihi, SonKullanmaTarihi
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE lic.usp_CheckLicense
    @HardwareId VARCHAR(64),
    @IpAddress  VARCHAR(45) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Now               DATETIME2(0) = SYSDATETIME(),
            @Gecerli           BIT          = 0,
            @Mesaj             NVARCHAR(250),
            @FirmaAdi          NVARCHAR(200),
            @KayitTarihi       DATETIME2(0),
            @SonKullanmaTarihi DATETIME2(0),
            @Aktif             BIT;

    SET @HardwareId = UPPER(LTRIM(RTRIM(@HardwareId)));

    SELECT @FirmaAdi          = FirmaAdi,
           @KayitTarihi       = KayitTarihi,
           @SonKullanmaTarihi = SonKullanmaTarihi,
           @Aktif             = Aktif
    FROM lic.Licenses
    WHERE HardwareId = @HardwareId;

    IF @@ROWCOUNT = 0
        SET @Mesaj = N'Bu cihaz için lisans bulunamadı.';
    ELSE IF @Aktif = 0
        SET @Mesaj = N'Lisans pasif durumda.';
    ELSE IF @SonKullanmaTarihi IS NOT NULL AND @SonKullanmaTarihi < @Now
        SET @Mesaj = N'Lisans süresi dolmuş.';
    ELSE
    BEGIN
        SET @Gecerli = 1;
        SET @Mesaj   = N'Lisans geçerli.';

        UPDATE lic.Licenses
        SET SonKontrolTarihi = @Now,
            SonKontrolIp     = @IpAddress
        WHERE HardwareId = @HardwareId;
    END

    INSERT INTO lic.CheckLogs (HardwareId, IpAddress, Gecerli, Mesaj)
    VALUES (@HardwareId, @IpAddress, @Gecerli, @Mesaj);

    SELECT Gecerli           = @Gecerli,
           Mesaj             = @Mesaj,
           FirmaAdi          = @FirmaAdi,
           KayitTarihi       = @KayitTarihi,
           SonKullanmaTarihi = @SonKullanmaTarihi;
END
GO

/* ---------------------------------------------------------------------
   usp_AddOrUpdateLicense: admin helper to register / extend a machine
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE lic.usp_AddOrUpdateLicense
    @HardwareId        VARCHAR(64),
    @FirmaAdi          NVARCHAR(200),
    @SonKullanmaTarihi DATETIME2(0)  = NULL,
    @Aktif             BIT           = 1,
    @Aciklama          NVARCHAR(500) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @HardwareId = UPPER(LTRIM(RTRIM(@HardwareId)));

    IF EXISTS (SELECT 1 FROM lic.Licenses WHERE HardwareId = @HardwareId)
        UPDATE lic.Licenses
        SET FirmaAdi          = @FirmaAdi,
            SonKullanmaTarihi = @SonKullanmaTarihi,
            Aktif             = @Aktif,
            Aciklama          = @Aciklama
        WHERE HardwareId = @HardwareId;
    ELSE
        INSERT INTO lic.Licenses (HardwareId, FirmaAdi, SonKullanmaTarihi, Aktif, Aciklama)
        VALUES (@HardwareId, @FirmaAdi, @SonKullanmaTarihi, @Aktif, @Aciklama);
END
GO

/* ---------------------------------------------------------------------
   Optional: least-privilege SQL login for the API (EXECUTE only).
   Replace <STRONG_PASSWORD> and uncomment.
   --------------------------------------------------------------------- */
/*
USE master;
IF SUSER_ID(N'xslt_api') IS NULL
    CREATE LOGIN xslt_api WITH PASSWORD = N'<STRONG_PASSWORD>', CHECK_POLICY = ON;
GO
USE XSLTLicenseDB;
IF USER_ID(N'xslt_api') IS NULL
    CREATE USER xslt_api FOR LOGIN xslt_api;
GRANT EXECUTE ON SCHEMA::lic TO xslt_api;
GO
*/

/* Example:
EXEC lic.usp_AddOrUpdateLicense
     @HardwareId = '<64_CHAR_HARDWARE_ID>',
     @FirmaAdi = N'Demo Firma',
     @SonKullanmaTarihi = '2027-12-31';
*/
