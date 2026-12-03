import { initializeApp, cert } from 'firebase-admin/app';
import { getMessaging } from 'firebase-admin/messaging';

function check(condition, message) {
  if (!condition) throw new Error(message);
}

async function main() {
  const version = '1.0.3';
  const build = '4';
  const accountJson = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
  check(accountJson, 'Missing FIREBASE_SERVICE_ACCOUNT_JSON.');

  const account = JSON.parse(accountJson);
  check(account.project_id === 'matjar-yemen', 'Wrong Firebase project.');
  check(account.client_email && account.private_key, 'Firebase service account is incomplete.');

  const app = initializeApp({
    credential: cert(account),
    projectId: 'matjar-yemen',
  });

  const apkUrl = 'https://github.com/mralmwry173-ship-it/matjar-yemen-android/releases/latest/download/app-release.apk';
  const websiteUrl = 'https://matjar-yemen.web.app/';
  const releaseUrl = 'https://github.com/mralmwry173-ship-it/matjar-yemen-android/releases/tag/v1.0.3';

  // Both URLs are in notification.body, not only in FCM data.
  const body = [
    'تحديث متجر يمن 1.0.3 متوفر الآن.',
    'رابط تنزيل التطبيق مباشرة:',
    apkUrl,
    'الموقع الرسمي:',
    websiteUrl,
    'وسّع الإشعار لعرض الرابطين كاملين.',
  ].join('\n');

  const messageId = await getMessaging(app).send({
    topic: 'all_users',
    notification: {
      title: 'روابط تحديث متجر يمن 1.0.3',
      body,
    },
    data: {
      type: 'app_update',
      route: '/notifications',
      version,
      build,
      apkUrl,
      websiteUrl,
      releaseUrl,
    },
    android: {
      priority: 'high',
      notification: {
        channelId: 'matjar_default_channel',
        tag: 'matjar-app-update-visible-links-1.0.3-4',
        priority: 'max',
        visibility: 'public',
      },
    },
  });

  console.log('SUCCESS: visible-links correction sent to topic all_users.');
  console.log('Version: 1.0.3+4');
  console.log('APK URL included in notification body: ' + apkUrl);
  console.log('Website URL included in notification body: ' + websiteUrl);
  console.log('Firebase message ID: ' + messageId);
}

main().catch((error) => {
  console.error('Visible-links notification failed:', error.message);
  process.exitCode = 1;
});
