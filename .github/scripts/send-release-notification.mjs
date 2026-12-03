import { createHash } from 'node:crypto';
import { appendFile } from 'node:fs/promises';
import { initializeApp, cert } from 'firebase-admin/app';
import { FieldPath, FieldValue, getFirestore } from 'firebase-admin/firestore';
import { getMessaging } from 'firebase-admin/messaging';

function check(condition, message) {
  if (!condition) throw new Error(message);
}

function safeNotificationId(version, build, uid) {
  const identity = createHash('sha256')
    .update(`${version}+${build}|${uid}`)
    .digest('hex')
    .slice(0, 32);
  return `app_update_${version.replace(/[^0-9]+/g, '_')}_${build}_${identity}`;
}

async function saveUpdateToEveryActiveInbox({ db, version, build, apkUrl, websiteUrl, releaseUrl, notes }) {
  const title = `تحديث جديد لتطبيق متجر يمن ${version}`;
  const body = `الإصدار ${version} متوفر الآن. يمكنك الرجوع إلى هذا الإشعار في أي وقت لتنزيل التحديث أو زيارة الموقع الرسمي.`;
  const notificationData = {
    type: 'app_update',
    version,
    build: String(build),
    apkUrl,
    websiteUrl,
    releaseUrl,
    releaseNotes: notes,
  };

  let lastDocument = null;
  let scannedCount = 0;
  let recipientCount = 0;
  let savedCount = 0;
  let existingCount = 0;
  let skippedCount = 0;

  while (true) {
    let query = db.collection('users')
      .orderBy(FieldPath.documentId())
      .limit(250);
    if (lastDocument) query = query.startAfter(lastDocument);

    const page = await query.get();
    if (page.empty) break;
    scannedCount += page.size;

    const activeUsers = page.docs.filter((userDoc) => {
      const user = userDoc.data() ?? {};
      const status = String(user.status || '').trim().toLowerCase();
      const deletion = String(user.deletionStatus || '').trim().toLowerCase();
      return !['suspended', 'disabled'].includes(status) &&
        !['pending', 'processing'].includes(deletion);
    });

    const recipientRefs = activeUsers.map((userDoc) => ({
      uid: userDoc.id,
      ref: db.collection('notifications').doc(
        safeNotificationId(version, build, userDoc.id),
      ),
    }));

    if (recipientRefs.length) {
      const existing = await db.getAll(...recipientRefs.map((item) => item.ref));
      const batch = db.batch();
      let writes = 0;

      for (let index = 0; index < recipientRefs.length; index += 1) {
        const item = recipientRefs[index];
        if (existing[index].exists) {
          existingCount += 1;
          continue;
        }

        batch.create(item.ref, {
          recipientUid: item.uid,
          senderUid: 'system',
          title,
          body,
          type: 'app_update',
          data: notificationData,
          isRead: false,
          createdAt: FieldValue.serverTimestamp(),
          persistent: true,
        });
        writes += 1;
      }

      if (writes > 0) {
        await batch.commit();
        savedCount += writes;
      }
      recipientCount += recipientRefs.length;
      skippedCount += page.size - activeUsers.length;
    } else {
      skippedCount += page.size;
    }

    lastDocument = page.docs[page.docs.length - 1];
    if (page.size < 250) break;
  }

  return { scannedCount, recipientCount, savedCount, existingCount, skippedCount };
}

async function main() {
  const version = String(process.env.APK_VERSION || '').trim();
  const build = Number(process.env.APK_BUILD);
  const tag = String(process.env.RELEASE_TAG || '').trim();
  const serviceAccountJson = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
  const sendFcm = String(process.env.SEND_FCM || 'false').toLowerCase() === 'true';

  check(/^\d+(\.\d+){1,3}$/.test(version), 'Invalid APK version.');
  check(Number.isSafeInteger(build) && build >= 1, 'Invalid APK build number.');
  check(tag === 'v' + version, 'Release tag does not match APK version.');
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
  const db = getFirestore(app);

  const releaseUrl = 'https://github.com/mralmwry173-ship-it/matjar-yemen-android/releases/tag/' + encodeURIComponent(tag);
  const apkUrl = 'https://github.com/mralmwry173-ship-it/matjar-yemen-android/releases/download/' + encodeURIComponent(tag) + '/app-release.apk';
  const websiteUrl = 'https://matjar-yemen.web.app/';
  const notes = String(process.env.RELEASE_NOTES || '').trim().slice(0, 1200) ||
    'تحديثات وتحسينات تطبيق متجر يمن.';

  // Save first. The inbox item remains after the system push is dismissed.
  const inbox = await saveUpdateToEveryActiveInbox({
    db, version, build, apkUrl, websiteUrl, releaseUrl, notes,
  });

  console.log('SUCCESS: app update saved to Firestore user inboxes.');
  console.log('Version: ' + version + '+' + build);
  console.log('Scanned user accounts: ' + inbox.scannedCount);
  console.log('Eligible recipients: ' + inbox.recipientCount);
  console.log('New in-app notifications saved: ' + inbox.savedCount);
  console.log('Existing notifications preserved: ' + inbox.existingCount);
  console.log('Inactive/deletion-pending accounts skipped: ' + inbox.skippedCount);

  let messageId = null;
  if (sendFcm) {
    const notificationBody = [
      'الإصدار ' + version + ' متوفر الآن.',
      'رابط تنزيل التطبيق مباشرة:',
      apkUrl,
      'الموقع الرسمي:',
      websiteUrl,
      'وسّع الإشعار لعرض الرابطين كاملين.',
    ].join('\n');

    messageId = await getMessaging(app).send({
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
        websiteUrl,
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
    console.log('Firebase message ID: ' + messageId);
  } else {
    console.log('PERSIST-ONLY MODE: no FCM push was sent.');
  }

  if (process.env.GITHUB_STEP_SUMMARY) {
    await appendFile(
      process.env.GITHUB_STEP_SUMMARY,
      '## Matjar Yemen update inbox persistence\\n' +
        '- Version: ' + version + '+' + build + '\\n' +
        '- Active inbox recipients: ' + inbox.recipientCount + '\\n' +
        '- New notifications saved: ' + inbox.savedCount + '\\n' +
        '- Existing notifications preserved: ' + inbox.existingCount + '\\n' +
        '- Inactive accounts skipped: ' + inbox.skippedCount + '\\n' +
        '- FCM push: ' + (sendFcm ? 'sent to all_users' : 'not sent (persist-only)') + '\\n' +
        '- APK: ' + apkUrl + '\\n' +
        '- Website: ' + websiteUrl + '\\n',
      'utf8',
    );
  }
}

main().catch((error) => {
  console.error('Matjar Yemen update processing failed:', error.message);
  process.exitCode = 1;
});
