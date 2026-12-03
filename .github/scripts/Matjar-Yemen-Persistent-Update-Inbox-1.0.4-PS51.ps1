#Requires -Version 5.1
[CmdletBinding()]
param(
    [string]$ProjectRoot = 'C:\Users\M.tech\Desktop\matjar_yemen',
    [switch]$SkipIndexesDeploy
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$TargetVersion = '1.0.4'
$TargetBuild = '5'
$TargetPubspecVersion = '1.0.4+5'
$PackageName = 'com.yemenstore.matjar_yemen'
$ExpectedSignerSha256 = '40CC0703AB769A2A96A831C88B1FC70BA94E6990765B44B5DB79E6E5FDBF7BC6'
$FirebaseProject = 'matjar-yemen'

$Relative = @{
    Screen = 'lib\features\notifications\presentation\notifications_screen.dart'
    Provider = 'lib\providers\notifications_provider.dart'
    Activity = 'android\app\src\main\kotlin\com\yemenstore\matjar_yemen\MainActivity.kt'
    Pubspec = 'pubspec.yaml'
    Indexes = 'firestore.indexes.json'
}

function Stop-Matjar([string]$Message) { throw ("STOP: " + $Message) }

function Read-ProjectText([string]$RelativePath) {
    $Path = Join-Path $ProjectRoot $RelativePath
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { Stop-Matjar ("الملف غير موجود: " + $RelativePath) }
    return [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
}

function Write-ProjectText([string]$RelativePath, [string]$Value) {
    $Path = Join-Path $ProjectRoot $RelativePath
    $Encoding = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Value, $Encoding)
}

function Replace-ExactlyOnce {
    param([string]$Text, [string]$Old, [string]$New, [string]$Label)
    $NL = [string][char]10
    $CR = [string][char]13
    $NormalizedText = $Text.Replace(($CR + $NL), $NL).Replace($CR, $NL)
    $NormalizedOld = $Old.Replace(($CR + $NL), $NL).Replace($CR, $NL)
    $NormalizedNew = $New.Replace(($CR + $NL), $NL).Replace($CR, $NL)
    $Count = ([regex]::Matches($NormalizedText, [regex]::Escape($NormalizedOld))).Count
    if ($Count -ne 1) { Stop-Matjar ("توقعت موضعاً واحداً للتعديل [" + $Label + "] ووجدت " + $Count + ". لم يتم حفظ التعديلات.") }
    return $NormalizedText.Replace($NormalizedOld, $NormalizedNew)
}

function Test-NotificationCompositeIndex([object]$Config) {
    foreach ($Index in @($Config.indexes)) {
        if ($null -eq $Index -or $Index.collectionGroup -ne 'notifications' -or $Index.queryScope -ne 'COLLECTION') { continue }
        $HasRecipient = $false
        $HasCreatedAt = $false
        foreach ($Field in @($Index.fields)) {
            if ($Field.fieldPath -eq 'recipientUid' -and $Field.order -eq 'ASCENDING') { $HasRecipient = $true }
            if ($Field.fieldPath -eq 'createdAt' -and $Field.order -eq 'DESCENDING') { $HasCreatedAt = $true }
        }
        if ($HasRecipient -and $HasCreatedAt) { return $true }
    }
    return $false
}

Write-Host ''
Write-Host '============================================================' -ForegroundColor Cyan
Write-Host 'متجر يمن | إشعارات التحديث المحفوظة | الإصدار 1.0.4+5' -ForegroundColor Cyan
Write-Host 'بناء تدريجي: لا flutter clean ولا pub get ولا حذف للكاش' -ForegroundColor Cyan
Write-Host '============================================================' -ForegroundColor Cyan

if (-not (Test-Path -LiteralPath $ProjectRoot -PathType Container)) { Stop-Matjar ("مجلد المشروع غير موجود: " + $ProjectRoot) }
foreach ($Tool in @('flutter', 'dart')) {
    if (-not (Get-Command $Tool -ErrorAction SilentlyContinue)) { Stop-Matjar ("الأداة غير موجودة في PATH: " + $Tool) }
}
Set-Location -LiteralPath $ProjectRoot

# Read and validate all files before making any change.
$Original = @{}
$Updated = @{}
foreach ($Key in $Relative.Keys) {
    $Original[$Key] = Read-ProjectText $Relative[$Key]
    $Updated[$Key] = $Original[$Key]
}

if ($Updated.Pubspec -notmatch '(?m)^\s{2}url_launcher\s*:') {
    Stop-Matjar 'حزمة url_launcher غير موجودة. لم أضف أي حزمة جديدة حتى لا أستهلك الإنترنت.'
}

try { $IndexConfig = $Updated.Indexes | ConvertFrom-Json }
catch { Stop-Matjar ("تعذر تحليل firestore.indexes.json: " + $_.Exception.Message) }

if (-not (Test-NotificationCompositeIndex $IndexConfig)) {
    Stop-Matjar 'فهرس notifications (recipientUid ASC + createdAt DESC) غير موجود في ملف الفهارس. أوقفت التنفيذ قبل تعديل الملفات.'
}

# 1) Remove the 100-notification limit while preserving Firestore sorting.
$Provider = $Updated.Provider
if ($Provider -notmatch "\.where\('recipientUid',\s*isEqualTo:\s*uid\)") { Stop-Matjar 'لم أجد استعلام إشعارات المستخدم.' }
if ($Provider -notmatch "\.orderBy\('createdAt',\s*descending:\s*true\)") { Stop-Matjar 'لم أجد ترتيب الإشعارات حسب createdAt تنازلياً.' }

$QueryLimitPattern = [regex]::new("(?s)(\.where\('recipientUid',\s*isEqualTo:\s*uid\)\s*\.orderBy\('createdAt',\s*descending:\s*true\))\s*\.limit\(100\)")
$QueryLimitMatches = $QueryLimitPattern.Matches($Provider)
if ($QueryLimitMatches.Count -gt 1) { Stop-Matjar 'وجدت أكثر من استعلام مطابق لإزالة limit(100).' }
if ($QueryLimitMatches.Count -eq 1) {
    $Provider = $QueryLimitPattern.Replace($Provider, '$1', 1)
    Write-Host '[FIX] أزلت limit(100) من استعلام Firestore.' -ForegroundColor Green
} else {
    Write-Host '[OK] لا يوجد limit(100) في استعلام إشعارات المستخدم.' -ForegroundColor Green
}

$LocalTakePattern = [regex]::new('return\s+list\.take\(100\)\.toList\(growable:\s*false\)\s*;')
$LocalTakeMatches = $LocalTakePattern.Matches($Provider)
if ($LocalTakeMatches.Count -gt 1) { Stop-Matjar 'وجدت أكثر من حد محلي list.take(100).' }
if ($LocalTakeMatches.Count -eq 1) {
    $Provider = $LocalTakePattern.Replace($Provider, 'return list;', 1)
    Write-Host '[FIX] أزلت الحد المحلي الذي كان يمنع ظهور الإشعارات الأقدم.' -ForegroundColor Green
}
$Updated.Provider = $Provider

# 2) Add only SDK/plugin imports; url_launcher is already in pubspec.yaml.
$Screen = $Updated.Screen
if ($Screen -notmatch "(?m)^import 'package:flutter/material.dart';$") { Stop-Matjar 'لم أجد استيراد flutter/material.dart في شاشة الإشعارات.' }

if ($Screen -notmatch "(?m)^import 'package:flutter/services.dart';$") {
    $Screen = Replace-ExactlyOnce -Text $Screen -Old "import 'package:flutter/material.dart';" -New ("import 'package:flutter/material.dart';" + [Environment]::NewLine + "import 'package:flutter/services.dart';") -Label 'استيراد MethodChannel'
}
if ($Screen -notmatch "(?m)^import 'package:url_launcher/url_launcher.dart';$") {
    $Screen = Replace-ExactlyOnce -Text $Screen -Old "import 'package:flutter/services.dart';" -New ("import 'package:flutter/services.dart';" + [Environment]::NewLine + "import 'package:url_launcher/url_launcher.dart';") -Label 'استيراد url_launcher'
}

# 3) Locate the one notification tap method and add app_update handling after mark-as-read.
$HandlePattern = [regex]::new('(?ms)^  Future<void> _handleTap\(AppNotification n\) async \{.*?^  \}')
$HandleMatches = $HandlePattern.Matches($Screen)
if ($HandleMatches.Count -ne 1) { Stop-Matjar ("عدد دوال _handleTap المتطابقة ليس واحداً: " + $HandleMatches.Count) }

$HandleMethod = $HandleMatches[0].Value
if (-not $HandleMethod.Contains("n.type == 'app_update'")) {
    $MountedLine = '    if (!mounted) return;'
    $MountedCount = ([regex]::Matches($HandleMethod, [regex]::Escape($MountedLine))).Count
    if ($MountedCount -ne 1) { Stop-Matjar 'لم أجد موضع الإدراج الآمن بعد فحص mounted في _handleTap.' }

    $UpdateTap = @'

    // The saved notice stays in Firestore; marking it as read does not remove it.
    if (n.type == 'app_update') {
      await _showAppUpdateOptions(n);
      return;
    }
'@
    $HandleMethod = $HandleMethod.Replace($MountedLine, ($MountedLine + $UpdateTap))
    $Screen = $Screen.Remove($HandleMatches[0].Index, $HandleMatches[0].Length).Insert($HandleMatches[0].Index, $HandleMethod)
    Write-Host '[FIX] الضغط على إشعار تحديث محفوظ يفتح نافذة الخيارات.' -ForegroundColor Green
} else {
    Write-Host '[OK] شرط app_update موجود داخل _handleTap.' -ForegroundColor Green
}

$UpdateMethodsMarker = '  Future<void> _showAppUpdateOptions(AppNotification notification) async {'
if (-not $Screen.Contains($UpdateMethodsMarker)) {
    $HandleIndex = $Screen.IndexOf('  Future<void> _handleTap(AppNotification n) async {')
    if ($HandleIndex -lt 0) { Stop-Matjar 'تعذر تحديد موضع إضافة دوال التحديث.' }

    $UpdateMethods = @'
  static const String _matjarOfficialUpdateSite =
      'https://matjar-yemen.web.app/';

  Uri? _trustedAppUpdateUri(String rawUrl) {
    final Uri? uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'github.com' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }

    const String latestPath =
        '/mralmwry173-ship-it/matjar-yemen-android/releases/latest/download/app-release.apk';
    final RegExp versionedPath = RegExp(
      r'^/mralmwry173-ship-it/matjar-yemen-android/releases/download/v[0-9]+(\.[0-9]+){1,3}/app-release\.apk$',
    );
    if (uri.path != latestPath && !versionedPath.hasMatch(uri.path)) {
      return null;
    }
    return uri;
  }

  void _showUpdateMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _openUpdateUrl(Uri uri) async {
    try {
      final bool opened = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!opened && mounted) _showUpdateMessage('تعذر فتح رابط التحديث.');
    } catch (error, stackTrace) {
      debugPrint('[Notifications] فتح رابط التحديث فشل: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) _showUpdateMessage('تعذر فتح رابط التحديث.');
    }
  }

  Future<void> _downloadUpdateApk(Uri apkUri, String version) async {
    final String safeVersion = version.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final String fileName = 'Matjar-Yemen-' + safeVersion + '-' +
        DateTime.now().millisecondsSinceEpoch.toString() + '.apk';

    try {
      final int? downloadId = await const MethodChannel(
        'com.yemenstore.matjar_yemen/apk_downloader',
      ).invokeMethod<int>(
        'downloadApk',
        <String, Object>{
          'url': apkUri.toString(),
          'fileName': fileName,
        },
      );
      debugPrint('[Notifications] APK download queued: $downloadId');
      if (mounted) {
        _showUpdateMessage('بدأ تنزيل تحديث متجر يمن. راجع إشعار التنزيل في هاتفك.');
      }
    } on PlatformException catch (error, stackTrace) {
      debugPrint('[Notifications] Direct APK download failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        _showUpdateMessage('تعذر التنزيل المباشر؛ سيتم فتح رابط التحميل بالمتصفح.');
      }
      await _openUpdateUrl(apkUri);
    } catch (error, stackTrace) {
      debugPrint('[Notifications] APK download error: $error');
      debugPrintStack(stackTrace: stackTrace);
      await _openUpdateUrl(apkUri);
    }
  }

  Future<void> _showAppUpdateOptions(AppNotification notification) async {
    final String version =
        (notification.data['version'] ?? 'غير محدد').toString().trim();
    final String rawApkUrl =
        (notification.data['apkUrl'] ?? '').toString().trim();
    final Uri? apkUri = _trustedAppUpdateUri(rawApkUrl);

    if (apkUri == null) {
      _showUpdateMessage('رابط التحديث المحفوظ غير صالح أو غير موثوق.');
      return;
    }
    if (!mounted) return;

    final Uri websiteUri = Uri.parse(_matjarOfficialUpdateSite);
    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          icon: const Icon(
            Icons.system_update_alt_rounded,
            color: Color(0xFF168653),
            size: 34,
          ),
          title: const Text('تحديث متجر يمن'),
          content: Text(
            'الإصدار $version متاح للتنزيل. اختر طريقة المتابعة.',
            textAlign: TextAlign.center,
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('لاحقاً'),
            ),
            TextButton.icon(
              onPressed: () async {
                Navigator.of(dialogContext).pop();
                await _openUpdateUrl(websiteUri);
              },
              icon: const Icon(Icons.language_rounded),
              label: const Text('الموقع الرسمي'),
            ),
            TextButton.icon(
              onPressed: () async {
                Navigator.of(dialogContext).pop();
                await _openUpdateUrl(apkUri);
              },
              icon: const Icon(Icons.open_in_browser_rounded),
              label: const Text('فتح بالمتصفح'),
            ),
            FilledButton.icon(
              onPressed: () async {
                Navigator.of(dialogContext).pop();
                await _downloadUpdateApk(apkUri, version);
              },
              icon: const Icon(Icons.download_rounded),
              label: const Text('تنزيل مباشر'),
            ),
          ],
        );
      },
    );
  }

'@
    $Screen = $Screen.Insert($HandleIndex, $UpdateMethods)
    Write-Host '[FIX] إضافة أزرار التنزيل المباشر والمتصفح والموقع الرسمي.' -ForegroundColor Green
} else {
    Write-Host '[OK] دوال خيارات التحديث موجودة بالفعل.' -ForegroundColor Green
}
$Updated.Screen = $Screen

# 4) Permit the official latest URL and the official version-specific release URL.
$Activity = $Updated.Activity
$OldPathCondition = 'uri.encodedPath == TRUSTED_APK_PATH &&'
$NewPathCondition = @'
(uri.encodedPath == TRUSTED_APK_PATH ||
 uri.encodedPath?.matches(
     Regex("^/mralmwry173-ship-it/matjar-yemen-android/releases/download/v[0-9]+(\\.[0-9]+){1,3}/app-release\\.apk$")
 ) == true) &&
'@
if ($Activity.Contains($OldPathCondition)) {
    $Activity = Replace-ExactlyOnce -Text $Activity -Old $OldPathCondition -New $NewPathCondition -Label 'السماح برابط APK ذي الإصدار الثابت'
    Write-Host '[FIX] السماح برابط GitHub الخاص بالإصدار v1.0.3 وما بعده.' -ForegroundColor Green
} elseif ($Activity -notmatch 'releases/download/v\[0-9\]\+') {
    Stop-Matjar 'لم أجد شرط TRUSTED_APK_PATH المتوقع في MainActivity.kt. لم أستبدل ملف Android كاملاً.'
} else {
    Write-Host '[OK] MainActivity يسمح بالفعل بروابط الإصدارات المحددة.' -ForegroundColor Green
}
$Updated.Activity = $Activity

# 5) Version bump with guard against silently skipping another release.
$Pubspec = $Updated.Pubspec
$VersionMatch = [regex]::Match($Pubspec, '(?m)^version:\s*(?<value>[^\r\n#]+)')
if (-not $VersionMatch.Success) { Stop-Matjar 'لم أجد سطر version في pubspec.yaml.' }
$CurrentVersion = $VersionMatch.Groups['value'].Value.Trim()

if ($CurrentVersion -eq '1.0.3+4') {
    $Pubspec = $Pubspec.Remove($VersionMatch.Index, $VersionMatch.Length).Insert($VersionMatch.Index, ('version: ' + $TargetPubspecVersion))
} elseif ($CurrentVersion -ne $TargetPubspecVersion) {
    Stop-Matjar ("الإصدار المحلي [" + $CurrentVersion + "] ليس 1.0.3+4. أوقفت العملية حتى لا أتجاوز إصداراً آخر.")
}
$Updated.Pubspec = $Pubspec

# Final pre-write checks.
if ($Updated.Screen -notmatch 'await _showAppUpdateOptions\(n\)') { Stop-Matjar 'لم يثبت ربط إشعار التحديث بنافذة الخيارات.' }
if ($Updated.Provider -match '\.limit\(100\)') { Stop-Matjar 'ما زال limit(100) موجوداً في مزود الإشعارات.' }
if ($Updated.Screen -notmatch 'NotificationService\.markAsRead') { Stop-Matjar 'اختفى markAsRead من شاشة الإشعارات؛ أوقفت التعديل.' }

# 6) Make backups, then write only changed files.
$BackupStamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$BackupRoot = Join-Path $ProjectRoot ('_backups\persistent_update_inbox_1.0.4_' + $BackupStamp)
New-Item -ItemType Directory -Path $BackupRoot -Force | Out-Null
$ChangedKeys = @()

foreach ($Key in $Relative.Keys) {
    if ($Updated[$Key] -cne $Original[$Key]) {
        $BackupPath = Join-Path $BackupRoot $Relative[$Key]
        New-Item -ItemType Directory -Path (Split-Path -Parent $BackupPath) -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $ProjectRoot $Relative[$Key]) -Destination $BackupPath -Force
        $ChangedKeys += $Key
    }
}

try {
    foreach ($Key in $ChangedKeys) { Write-ProjectText $Relative[$Key] $Updated[$Key] }
} catch {
    Write-Host '[ERROR] خطأ حفظ؛ استعادة النسخ الأصلية...' -ForegroundColor Red
    foreach ($Key in $ChangedKeys) {
        $BackupPath = Join-Path $BackupRoot $Relative[$Key]
        if (Test-Path -LiteralPath $BackupPath -PathType Leaf) {
            Copy-Item -LiteralPath $BackupPath -Destination (Join-Path $ProjectRoot $Relative[$Key]) -Force
        }
    }
    throw
}

Write-Host ''
Write-Host ('النسخ الاحتياطية: ' + $BackupRoot) -ForegroundColor Yellow
foreach ($Key in $ChangedKeys) { Write-Host ('[UPDATED] ' + $Relative[$Key]) -ForegroundColor Green }

# 7) Format and analyze only changed Dart targets; no package download.
Write-Host ''
Write-Host '1/5 تنسيق ملفات Dart...' -ForegroundColor Cyan
& dart format $Relative.Screen $Relative.Provider
if ($LASTEXITCODE -ne 0) { Stop-Matjar 'فشل dart format. النسخ الاحتياطية محفوظة.' }

Write-Host ''
Write-Host '2/5 فحص ملفات Dart باستخدام الحزم المحلية فقط...' -ForegroundColor Cyan
& flutter analyze --no-pub $Relative.Screen $Relative.Provider
if ($LASTEXITCODE -ne 0) { Stop-Matjar 'فشل flutter analyze. لم أبدأ بناء APK. أرسل أخطاء التحليل.' }

# 8) Deploy the Firestore indexes only. Use -SkipIndexesDeploy if already deployed.
if (-not $SkipIndexesDeploy) {
    if (-not (Get-Command firebase -ErrorAction SilentlyContinue)) {
        Stop-Matjar 'Firebase CLI غير موجود. أعد التشغيل مع -SkipIndexesDeploy فقط إن كان الفهرس منشوراً بالفعل.'
    }
    Write-Host ''
    Write-Host '3/5 نشر فهارس Firestore فقط...' -ForegroundColor Cyan
    & firebase deploy --only firestore:indexes --project $FirebaseProject --non-interactive
    if ($LASTEXITCODE -ne 0) { Stop-Matjar 'فشل نشر الفهارس. لم أبدأ بناء APK.' }
} else {
    Write-Host '[SKIP] تجاوز نشر فهارس Firestore حسب الخيار.' -ForegroundColor Yellow
}

# 9) Incremental release build. Keep existing Flutter and Gradle caches.
$Jbr = 'C:\Program Files\Android\Android Studio\jbr'
if (Test-Path -LiteralPath (Join-Path $Jbr 'bin\java.exe')) {
    $env:JAVA_HOME = $Jbr
    $env:Path = ($Jbr + '\bin;' + $env:Path)
}

Write-Host ''
Write-Host '4/5 بناء APK تدريجياً باستخدام الملفات المؤقتة والكاش الموجود...' -ForegroundColor Cyan
Write-Host 'لا flutter clean ولا flutter pub get ولا Gradle refresh.' -ForegroundColor Yellow
& flutter build apk --release --no-pub
if ($LASTEXITCODE -ne 0) { Stop-Matjar 'فشل البناء التدريجي. لم يتم حذف الكاش؛ أرسل آخر مخرجات البناء.' }

$BuiltApk = Join-Path $ProjectRoot 'build\app\outputs\flutter-apk\app-release.apk'
if (-not (Test-Path -LiteralPath $BuiltApk -PathType Leaf)) { Stop-Matjar 'ملف APK غير موجود بعد البناء.' }

# 10) Verify app id, versionCode, versionName and the official signing certificate.
$SdkRoot = $env:ANDROID_SDK_ROOT
if ([string]::IsNullOrWhiteSpace($SdkRoot)) { $SdkRoot = $env:ANDROID_HOME }
if ([string]::IsNullOrWhiteSpace($SdkRoot)) { $SdkRoot = Join-Path $env:LOCALAPPDATA 'Android\Sdk' }

$BuildToolsRoot = Join-Path $SdkRoot 'build-tools'
if (-not (Test-Path -LiteralPath $BuildToolsRoot -PathType Container)) { Stop-Matjar ('Android build-tools غير موجود: ' + $BuildToolsRoot) }

$ToolDirs = @(Get-ChildItem -LiteralPath $BuildToolsRoot -Directory | Sort-Object {
    try { [version]$_.Name } catch { [version]'0.0' }
})
if ($ToolDirs.Count -eq 0) { Stop-Matjar 'لم يتم العثور على Android build-tools.' }
$BuildTools = $ToolDirs[-1].FullName
$Aapt = Join-Path $BuildTools 'aapt.exe'
$ApkSigner = Join-Path $BuildTools 'apksigner.bat'
if (-not (Test-Path -LiteralPath $Aapt -PathType Leaf)) { Stop-Matjar 'aapt.exe غير موجود.' }
if (-not (Test-Path -LiteralPath $ApkSigner -PathType Leaf)) { Stop-Matjar 'apksigner.bat غير موجود.' }

Write-Host ''
Write-Host '5/5 فحص هوية التطبيق وتوقيع APK...' -ForegroundColor Cyan
$Badging = (& $Aapt dump badging $BuiltApk 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0) { Stop-Matjar 'تعذرت قراءة معلومات APK.' }

$PackageMatch = [regex]::Match($Badging, "(?m)^package: name='([^']+)' versionCode='([^']+)' versionName='([^']+)'")
if (-not $PackageMatch.Success) { Stop-Matjar 'تعذر استخراج بيانات الحزمة من APK.' }
if ($PackageMatch.Groups[1].Value -ne $PackageName) { Stop-Matjar ('معرف التطبيق غير صحيح: ' + $PackageMatch.Groups[1].Value) }
if ($PackageMatch.Groups[2].Value -ne $TargetBuild -or $PackageMatch.Groups[3].Value -ne $TargetVersion) {
    Stop-Matjar ('رقم الإصدار في APK غير صحيح: ' + $PackageMatch.Groups[3].Value + '+' + $PackageMatch.Groups[2].Value)
}

$SignerOutput = (& $ApkSigner verify --verbose --print-certs $BuiltApk 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0) { Stop-Matjar 'فشل التحقق من توقيع APK.' }
$CertMatch = [regex]::Match($SignerOutput, '(?im)certificate SHA-256 digest:\s*([0-9a-f:]+)')
if (-not $CertMatch.Success) { Stop-Matjar 'تعذر استخراج بصمة شهادة APK.' }
$ActualSigner = ($CertMatch.Groups[1].Value -replace ':', '').ToUpperInvariant()
if ($ActualSigner -ne $ExpectedSignerSha256) {
    Stop-Matjar ('شهادة APK لا تطابق توقيع متجر يمن الرسمي: ' + $ActualSigner)
}

$Downloads = Join-Path $env:USERPROFILE 'Downloads'
New-Item -ItemType Directory -Path $Downloads -Force | Out-Null
$FinalApk = Join-Path $Downloads 'Matjar-Yemen-1.0.4-FINAL.apk'
Copy-Item -LiteralPath $BuiltApk -Destination $FinalApk -Force

$FinalHash = (Get-FileHash -LiteralPath $FinalApk -Algorithm SHA256).Hash
$FinalSize = (Get-Item -LiteralPath $FinalApk).Length

Write-Host ''
Write-Host '============================================================' -ForegroundColor Green
Write-Host 'نجح تجهيز APK متجر يمن 1.0.4+5 والتحقق من توقيعه الرسمي.' -ForegroundColor Green
Write-Host ('APK: ' + $FinalApk) -ForegroundColor Green
Write-Host ('الحجم: ' + [math]::Round($FinalSize / 1MB, 2) + ' MB')
Write-Host ('SHA-256: ' + $FinalHash)
Write-Host ('النسخ الاحتياطية: ' + $BackupRoot) -ForegroundColor Yellow
Write-Host 'لم يتم تشغيل flutter clean أو pub get.' -ForegroundColor Green
Write-Host 'لم يتم رفع APK أو إرسال إشعار جديد.' -ForegroundColor Yellow
Write-Host 'اختبر APK على الهاتف قبل النشر.' -ForegroundColor Cyan
Write-Host '============================================================' -ForegroundColor Green
