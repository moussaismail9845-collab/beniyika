(() => {
  let deferredInstallPrompt;
  let installedDuringSession = false;
  const standalone = window.matchMedia('(display-mode: standalone)');
  const subscribers = new Set();
  const isInstalled = () => installedDuringSession ||
    standalone.matches || navigator.standalone === true;
  const notify = () => subscribers.forEach(callback => callback());

  window.addEventListener('beforeinstallprompt', event => {
    event.preventDefault();
    deferredInstallPrompt = event;
  });
  window.addEventListener('appinstalled', () => {
    installedDuringSession = true;
    deferredInstallPrompt = undefined;
    notify();
  });
  standalone.addEventListener?.('change', notify);

  window.isPwaInstalled = isInstalled;
  window.watchPwaInstalled = callback => {
    subscribers.add(callback);
    return () => subscribers.delete(callback);
  };
  window.triggerPwaInstall = async () => {
    if (isInstalled()) return 'installed';
    if (!deferredInstallPrompt) return 'unavailable';
    const prompt = deferredInstallPrompt;
    deferredInstallPrompt = undefined;
    try {
      // Invoke the native prompt synchronously from the user's click.
      await prompt.prompt();
      const choice = await prompt.userChoice;
      if (choice.outcome === 'accepted') {
        installedDuringSession = true;
        notify();
        return 'installed';
      }
      return 'dismissed';
    } catch (error) {
      console.warn('Could not open installation prompt:', error);
      return 'unavailable';
    }
  };
})();
