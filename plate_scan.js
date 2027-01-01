(() => {
  const base = new URL('ocr/', document.baseURI);
  let loading;
  function load() {
    if (!loading) loading = new Promise((resolve, reject) => {
      const tag = document.createElement('script');
      tag.src = new URL('tesseract.min.js', base);
      tag.onload = resolve;
      tag.onerror = () => { loading = null; reject(new Error('OCR unavailable')); };
      document.head.appendChild(tag);
    });
    return loading;
  }

  // The user frames one line of text. Never transmit or persist camera pixels.
  window.readWashPlate = async bytes => {
    if (!bytes.length || bytes.length > 20000000) return '';
    let worker, bitmap, timer;
    let stopped = false;
    async function run() {
      await load();
      if (stopped) return '';
      bitmap = await createImageBitmap(new Blob([bytes]));
      if (stopped) { bitmap.close(); return ''; }
      const canvas = document.createElement('canvas');
      const scale = Math.min(2, 1600 / Math.max(bitmap.width, bitmap.height));
      canvas.width = Math.round(bitmap.width * scale);
      canvas.height = Math.round(bitmap.height * scale);
      const ctx = canvas.getContext('2d');
      ctx.filter = 'grayscale(100%) contrast(150%)';
      ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
      bitmap.close();
      bitmap = null;
      worker = await window.Tesseract.createWorker('eng', 1, {
        workerPath: new URL('worker.min.js', base).href,
        corePath: new URL('tesseract-core-lstm.wasm.js', base).href,
        langPath: base.href, workerBlobURL: false,
        errorHandler: () => {},
      });
      if (stopped) { await worker.terminate(); return ''; }
      await worker.setParameters({
        tessedit_pageseg_mode: '7',
        tessedit_char_whitelist: '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ',
      });
      return (await worker.recognize(canvas)).data.text.trim();
    }
    try {
      return await Promise.race([run(), new Promise(resolve => {
        timer = setTimeout(() => resolve(''), 25000);
      })]);
    } catch (_) { return ''; }
    finally { stopped = true; clearTimeout(timer); bitmap?.close(); await worker?.terminate(); }
  };
})();
