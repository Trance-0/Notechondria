// Reflect the saved app preferences before Flutter's first frame. Nothing
// in this script needs a network connection or writes to browser storage.
(() => {
  const root = document.querySelector('#nc-boot');
  const label = root.querySelector('strong');
  const detail = root.querySelector('span');
  const button = root.querySelector('button');
  const app = document.documentElement.dataset.app;
  function read(key) {
    try {
      let value = JSON.parse(localStorage.getItem('flutter.notechondria.' + key));
      if (typeof value === 'string') value = JSON.parse(value);
      return value || {};
    } catch { return {}; }
  }
  const settings = read(app + '.local_settings');
  const lang = settings.locale && settings.locale !== 'system' ? settings.locale : navigator.language;
  const zh = String(lang).toLowerCase().startsWith('zh');
  const name = zh ? {editor: '记粒体编辑器', planner: '记粒体知识库', portal: '记粒体门户'}[app] : document.title;
  const dark = settings.theme_mode === 'D' ||
    (settings.theme_mode !== 'L' && matchMedia('(prefers-color-scheme: dark)').matches);
  document.documentElement.lang = zh ? 'zh' : 'en';
  document.title = label.textContent = name;
  detail.textContent = (zh ? '正在启动' : 'Starting ') + name;
  button.textContent = zh ? '重新加载' : 'Reload';
  button.onclick = () => location.reload();
  root.classList.toggle('dark', dark);

  let image;
  const key = settings.splash_image_local;
  if (app === 'portal' && key === 'local://app-splash/startup-image') {
    try {
      const open = indexedDB.open('notechondria_attachments');
      // Never create a second, incomplete copy of the attachment store.
      open.onupgradeneeded = () => open.transaction.abort();
      open.onsuccess = () => {
        const db = open.result;
        if (db.objectStoreNames.contains('entries')) {
          const get = db.transaction('entries').objectStore('entries').get(key);
          get.onsuccess = () => {
            if (!get.result?.bytes || !root.isConnected) return;
            image = URL.createObjectURL(new Blob([get.result.bytes]));
            root.style.backgroundImage = 'linear-gradient(transparent, #0009), url(' + image + ')';
            root.style.color = 'white';
          };
        }
        db.close();
      };
    } catch { /* The solid color remains usable when storage is blocked. */ }
  }

  function problem(state, stage, cause) {
    if (!root.isConnected || root.dataset.state === 'failed') return;
    root.dataset.state = state;
    const failed = state === 'failed';
    label.textContent = name + (zh ? (failed ? '未能启动' : '加载时间较长')
      : (failed ? ' could not start' : ' is taking longer than expected'));
    detail.textContent = 'Web bootstrap / ' + stage + ' — ' + cause;
    button.hidden = false;
  }
  window.ncBootFailed = (stage, cause) => problem('failed', stage, cause);
  function onError(event) {
    const source = (event.filename || '').split(/[?#]/)[0];
    if (/flutter(_bootstrap)?\.js|main\.dart\.(m?js|wasm)|canvaskit/.test(source)) {
      window.ncBootFailed('Flutter loader', source.split('/').pop());
    }
  }
  function onRejected() {
    if (!document.querySelector('flutter-view, flt-glass-pane')) {
      window.ncBootFailed('Flutter loader', zh ? '无法初始化应用，请重新加载。' : 'Initialization failed. Reload to retry.');
    }
  }
  const slow = setTimeout(() => problem('slow', 'first frame',
    zh ? '等待超过 20 秒。可以继续等待或重新加载。' : 'No frame after 20 seconds. Keep waiting or reload.'), 20000);
  addEventListener('error', onError);
  addEventListener('unhandledrejection', onRejected);
  addEventListener('flutter-first-frame', () => {
    clearTimeout(slow);
    removeEventListener('error', onError);
    removeEventListener('unhandledrejection', onRejected);
    if (image) URL.revokeObjectURL(image);
    root.remove();
  }, {once: true});
})();
