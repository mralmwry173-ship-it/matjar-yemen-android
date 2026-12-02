import { appendFile } from 'node:fs/promises';
import { initializeApp, cert } from 'firebase-admin/app';
import { getMessaging } from 'firebase-admin/messaging';

function check(condition, message) {
  if (!condition) throw new Error(message);
}

async function main() {
  const version = String(process.env.APK_VERSION || '').trim();
  const build = Number(process.env.APK_BUILD);
  const tag = String(process.env.RELEASE_TAG || '').trim();
  const serviceAccountJson = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;

  check(/^\d+(\.\d+){1,3}$/.test(version), 'Invalid APK version.');
  check(Number.isSafeInteger(build) && build >= 0, 'Invalid APK build number.');
  check(tag === 'v' + version, 'Release tag does not match the APK version.');
  check(serviceAccountJson, 'Missing secret FIREBASE_SERVICE_ACCOUNT_JSON.');

  let account;
  try {
    account = JSON.parse(serviceAccountJson);
  } catch {
    throw new Error('FIREBASE_SERVICE_ACCOUNT_JSON is not valid JSON.');
  }

  check(account.project_id === 'matjar-yemen', 'Firebase service account belongs to the wrong project.');
  check(account.client_email && account.private_key, 'Firebase service account JSON is incomplete.');

  const app = initializeApp({
    credential: cert(account),
    projectId: 'matjar-yemen',
  });

  const releaseUrl =
    'https://github.com/mralmwry173-ship-it/matjar-yemen-android/releases/tag/' +
    encodeURIComponent(tag);
  const apkUrl =
    'https://github.com/mralmwry173-ship-it/matjar-yemen-android/releases/latest/download/app-release.apk';

  // 1.0.2+3 is the migration build: older installed APKs cannot be taught
  // remotely to open apkUrl. Direct notification-tap downloading starts after
  // users install this build. For this one transition, send them to the site.
  const isTapSupportMigration = version === '1.0.2' && build === 3;
  const notificationBody = isTapSupportMigration
    ? 'الإصدار ' + version + ' متوفر. افتح موقع متجر يمن: https://matjar-yemen-official-mralmwry173.netlify.app ثم اضغط «تحميل التطبيق APK».'
    : 'الإصدار ' + version + ' متوفر الآن. اضغط على الإشعار لبدء تنزيل ملف APK مباشرة، ثم افتح الملف واضغط «تثبيت».';

  const messageId = await getMessaging(app).send({
    topic: 'all_users',
    notification: {
      title: 'تحديث جديد لتطبيق متجر يمن',
      body: notificationBody,
    },
    data: {
      type: 'app_update',
      route: '/notifications',
      version,
      build: String(build),
      apkUrl,
      releaseUrl,
    },
    android: {
      priority: 'high',
      notification: {
        channelId: 'matjar_default_channel',
        tag: 'matjar-app-update-' + version + '-' + build,
      },
    },
  });

  console.log('SUCCESS: FCM notification sent to topic all_users.');
  console.log('Version: ' + version + '+' + build);
  console.log('APK: ' + apkUrl);
  console.log('Release: ' + releaseUrl);
  console.log('Firebase message ID: ' + messageId);

  if (process.env.GITHUB_STEP_SUMMARY) {
    await appendFile(
      process.env.GITHUB_STEP_SUMMARY,
      '## Matjar Yemen update notification\n' +
        '- Version: ' + version + '+' + build + '\n' +
        '- Target: FCM topic `all_users`\n' +
        '- Result: **Sent successfully**\n' +
        '- APK: ' + apkUrl + '\n' +
        '- Release: ' + releaseUrl + '\n',
      'utf8',
    );
  }
}

main().catch((error) => {
  console.error('Matjar Yemen FCM notification failed:', error.message);
  process.exitCode = 1;
});
