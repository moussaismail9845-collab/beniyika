import 'app_localizations.dart';

extension OfflineOwnerLocalizations on AppLocalizations {
  String offlineText(String key) =>
      _offlineStrings[locale.languageCode]?[key] ??
      _offlineStrings['en']![key] ??
      key;
}

const _offlineStrings = <String, Map<String, String>>{
  'en': {
    'offline_transition_requires_connection':
        'Changing vehicle status requires an internet connection.',
    'offline_live_stale': 'Live updates paused. Showing last known data.',
    'offline_drafts': 'Local intake only. Ownership is checked before syncing.',
    'stage_saved': 'Pending stages {n}',
    'stage_changed': 'Visit changed. Review the server status.',
    'wa_consent': 'Customer agreed to one automatic WhatsApp message when this car is ready.',
    'offline_summary':
        'Local queue: {pending} awaiting sync · {failed} need attention',
    'offline_saved_locally':
        'Saved on this device. Will sync automatically when connected.',
    'offline_view_pending': 'Local vehicle queue',
    'offline_waiting_sync': 'Waiting for synchronization',
    'offline_duplicate_remote': 'This plate is already active. Check the existing vehicle before retrying.',
    'offline_duplicate_local': 'This plate is already in the local queue.',
    'offline_rejected': 'Server rejected this entry. Check the data or permissions before retrying.',
    'offline_retry': 'Retry',
    'offline_discard_title': 'Remove local entry',
    'offline_discard_message': 'Remove this rejected local entry? This does not delete any server record.',
    'offline_privacy_notice': 'Unsent vehicles are stored on this device, including optional details. Keep this device private. They sync when this account reconnects.',
    'offline_no_pending': 'No pending local vehicles',
    'offline_storage_error': 'Local storage could not be accessed. Check device storage before adding more vehicles.',
    'offline_save_failed':
        'Could not save locally. Keep this form open and try again.',
    'offline_access_unavailable': 'Synchronization paused. Current ownership or subscription could not be verified.',
    'offline_manual_service': 'Enter manually',
    'offline_invalid_price': 'Enter a valid nonnegative price',
  },
  'tr': {
    'offline_transition_requires_connection':
        'Araç durumunu değiştirmek için internet bağlantısı gerekir.',
    'offline_live_stale': 'Canlı veri yok. Son kayıtlar gösteriliyor.',
    'offline_drafts': 'Yalnızca yerel araç kaydı. Eşitleme öncesi yetki kontrol edilir.',
    'stage_saved': 'Bekleyen durumlar {n}',
    'stage_changed': 'Ziyaret değişti. Güncel durumu kontrol edin.',
    'wa_consent': 'Müşteri araç hazır olduğunda tek bir otomatik WhatsApp mesajına izin verdi.',
    'offline_summary':
        'Yerel sıra: {pending} eşitleme bekliyor · {failed} kontrol edilmeli',
    'offline_saved_locally':
        'Bu cihaza kaydedildi. Bağlantı gelince otomatik eşitlenecek.',
    'offline_view_pending': 'Yerel araç sırası',
    'offline_waiting_sync': 'Eşitleme bekliyor',
    'offline_duplicate_remote': 'Bu plaka zaten aktif. Tekrar denemeden önce mevcut aracı kontrol edin.',
    'offline_duplicate_local': 'Bu plaka yerel sırada zaten var.',
    'offline_rejected': 'Sunucu kaydı reddetti. Tekrar denemeden önce veriyi veya izinleri kontrol edin.',
    'offline_retry': 'Yeniden dene',
    'offline_discard_title': 'Yerel kaydı kaldır',
    'offline_discard_message': 'Reddedilen yerel kayıt kaldırılsın mı? Sunucudaki hiçbir kayıt silinmez.',
    'offline_privacy_notice': 'Gönderilmemiş araçlar, isteğe bağlı bilgiler dahil, bu cihazda saklanır. Cihazınızı koruyun. Hesabınız yeniden bağlandığında eşitlenir.',
    'offline_no_pending': 'Bekleyen yerel araç yok',
    'offline_storage_error': 'Yerel depolamaya erişilemedi. Yeni araç eklemeden önce depolamayı kontrol edin.',
    'offline_save_failed':
        'Yerel kayıt yapılamadı. Formu açık tutup tekrar deneyin.',
    'offline_access_unavailable':
        'Eşitleme durduruldu. Sahiplik veya abonelik doğrulanamadı.',
    'offline_manual_service': 'Elle girin',
    'offline_invalid_price': 'Geçerli, negatif olmayan bir fiyat girin',
  },
  'ar': {
    'offline_transition_requires_connection':
        'تغيير حالة السيارة يتطلب اتصالاً بالإنترنت.',
    'offline_live_stale': 'التحديث متوقف. تظهر آخر بيانات معروفة.',
    'offline_drafts': 'يمكن حفظ سيارة محلياً فقط. تُراجع صلاحية الحساب قبل المزامنة.',
    'stage_saved': 'حالات بانتظار المزامنة {n}',
    'stage_changed': 'تغيّرت الزيارة على جهاز آخر. راجع حالة الخادم.',
    'wa_consent': 'وافق الزبون على تلقي رسالة واتساب تلقائية واحدة عند جاهزية هذه السيارة.',
    'offline_summary':
        'محلياً: {pending} بانتظار المزامنة · {failed} تحتاج مراجعة',
    'offline_saved_locally':
        'تم الحفظ على جهازك. ستتم المزامنة تلقائياً عند عودة الاتصال.',
    'offline_view_pending': 'السيارات المحفوظة محلياً',
    'offline_waiting_sync': 'بانتظار المزامنة',
    'offline_duplicate_remote':
        'هذه اللوحة نشطة بالفعل. تحقق من السيارة الموجودة قبل إعادة المحاولة.',
    'offline_duplicate_local': 'هذه اللوحة موجودة بالفعل في القائمة المحلية.',
    'offline_rejected':
        'رفض الخادم هذه العملية. راجع البيانات أو الصلاحية قبل إعادة المحاولة.',
    'offline_retry': 'إعادة المحاولة',
    'offline_discard_title': 'إزالة السجل المحلي',
    'offline_discard_message':
        'هل تريد إزالة هذا السجل المحلي المرفوض؟ لن يُحذف أي سجل من الخادم.',
    'offline_privacy_notice': 'تُحفظ السيارات غير المرسلة وتفاصيلها الاختيارية على هذا الجهاز. حافظ على خصوصية جهازك. تتم المزامنة عند اتصال هذا الحساب مجدداً.',
    'offline_no_pending': 'لا توجد سيارات محلية معلّقة',
    'offline_storage_error': 'تعذر الوصول إلى التخزين المحلي. تحقق من التخزين قبل إضافة المزيد من السيارات.',
    'offline_save_failed':
        'تعذر الحفظ محلياً. أبقِ النموذج مفتوحاً وحاول مجدداً.',
    'offline_access_unavailable':
        'توقفت المزامنة مؤقتاً. تعذر التحقق من ملكية المغسلة أو الاشتراك.',
    'offline_manual_service': 'أدخل الخدمة يدوياً',
    'offline_invalid_price': 'أدخل سعراً صحيحاً غير سالب',
  },
  'de': {
    'offline_transition_requires_connection': 'Zum Ändern des Fahrzeugstatus ist eine Internetverbindung erforderlich.',
    'offline_live_stale': 'Letzter bekannter Stand.',
    'offline_drafts': 'Nur lokale Erfassung. Berechtigung wird vor dem Abgleich geprüft.',
    'stage_saved': 'Ausstehende Änderungen {n}',
    'stage_changed': 'Besuch geändert. Status prüfen.',
    'wa_consent': 'Zustimmung für eine automatische WhatsApp-Nachricht, wenn das Auto fertig ist.',
    'offline_summary':
        'Lokal: {pending} warten auf Synchronisierung · {failed} zu prüfen',
    'offline_saved_locally': 'Auf diesem Gerät gespeichert. Die Synchronisierung erfolgt bei Verbindung.',
    'offline_view_pending': 'Lokale Fahrzeugwarteschlange',
    'offline_waiting_sync': 'Wartet auf Synchronisierung',
    'offline_duplicate_remote': 'Dieses Kennzeichen ist bereits aktiv. Prüfen Sie das vorhandene Fahrzeug.',
    'offline_duplicate_local':
        'Dieses Kennzeichen ist bereits lokal vorgemerkt.',
    'offline_rejected': 'Server hat den Eintrag abgelehnt. Prüfen Sie Daten oder Berechtigungen.',
    'offline_retry': 'Erneut versuchen',
    'offline_discard_title': 'Lokalen Eintrag entfernen',
    'offline_discard_message': 'Abgelehnten lokalen Eintrag entfernen? Serverdaten werden nicht gelöscht.',
    'offline_privacy_notice': 'Nicht gesendete Fahrzeuge und optionale Angaben werden auf diesem Gerät gespeichert. Schützen Sie es. Die Synchronisierung erfolgt bei erneuter Verbindung dieses Kontos.',
    'offline_no_pending': 'Keine ausstehenden lokalen Fahrzeuge',
    'offline_storage_error': 'Lokaler Speicher nicht erreichbar. Prüfen Sie den Speicher vor weiteren Einträgen.',
    'offline_save_failed': 'Lokal konnte nicht gespeichert werden. Formular offen lassen und erneut versuchen.',
    'offline_access_unavailable': 'Synchronisierung pausiert. Eigentum oder Abonnement konnte nicht geprüft werden.',
    'offline_manual_service': 'Manuell eingeben',
    'offline_invalid_price': 'Gültigen, nicht negativen Preis eingeben',
  },
  'fr': {
    'offline_transition_requires_connection': 'La modification du statut du véhicule nécessite une connexion Internet.',
    'offline_live_stale': 'Dernières données connues.',
    'offline_drafts': 'Saisie locale seulement. Accès vérifié avant synchronisation.',
    'stage_saved': 'Étapes en attente {n}',
    'stage_changed': 'Visite modifiée. Vérifiez son état.',
    'wa_consent': 'Accord du client pour un seul WhatsApp automatique quand le véhicule est prêt.',
    'offline_summary':
        'Local : {pending} en attente de synchronisation · {failed} à vérifier',
    'offline_saved_locally': 'Enregistré sur cet appareil. Synchronisation automatique au retour de la connexion.',
    'offline_view_pending': 'File locale des véhicules',
    'offline_waiting_sync': 'En attente de synchronisation',
    'offline_duplicate_remote':
        'Cette plaque est déjà active. Vérifiez le véhicule existant.',
    'offline_duplicate_local': 'Cette plaque est déjà dans la file locale.',
    'offline_rejected':
        'Le serveur a rejeté cet ajout. Vérifiez les données ou autorisations.',
    'offline_retry': 'Réessayer',
    'offline_discard_title': 'Retirer l’entrée locale',
    'offline_discard_message': 'Retirer cette entrée locale rejetée ? Aucun enregistrement serveur ne sera supprimé.',
    'offline_privacy_notice': 'Les véhicules non envoyés et leurs détails facultatifs sont enregistrés sur cet appareil. Protégez-le. Ils seront synchronisés à la reconnexion de ce compte.',
    'offline_no_pending': 'Aucun véhicule local en attente',
    'offline_storage_error': 'Stockage local inaccessible. Vérifiez le stockage avant tout nouvel ajout.',
    'offline_save_failed': 'Enregistrement local impossible. Gardez le formulaire ouvert et réessayez.',
    'offline_access_unavailable':
        'Synchronisation suspendue. Propriété ou abonnement non vérifié.',
    'offline_manual_service': 'Saisir manuellement',
    'offline_invalid_price': 'Saisir un prix valide non négatif',
  },
  'es': {
    'offline_transition_requires_connection':
        'Cambiar el estado del vehículo requiere conexión a Internet.',
    'offline_live_stale': 'Últimos datos disponibles.',
    'offline_drafts': 'Solo registro local. Se verifica el acceso antes de sincronizar.',
    'stage_saved': 'Estados pendientes {n}',
    'stage_changed': 'Visita modificada. Revisa el estado.',
    'wa_consent': 'El cliente acepta un WhatsApp automático cuando el vehículo esté listo.',
    'offline_summary':
        'Local: {pending} sin sincronizar · {failed} por revisar',
    'offline_saved_locally': 'Guardado en este dispositivo. Sincronización automática al volver la conexión.',
    'offline_view_pending': 'Cola local de vehículos',
    'offline_waiting_sync': 'Esperando sincronización',
    'offline_duplicate_remote':
        'Esta matrícula ya está activa. Comprueba el vehículo existente.',
    'offline_duplicate_local': 'Esta matrícula ya está en la cola local.',
    'offline_rejected':
        'El servidor rechazó el registro. Comprueba los datos o permisos.',
    'offline_retry': 'Reintentar',
    'offline_discard_title': 'Quitar entrada local',
    'offline_discard_message': '¿Quitar esta entrada local rechazada? No se eliminará ningún registro del servidor.',
    'offline_privacy_notice': 'Los vehículos no enviados y sus detalles opcionales se guardan en este dispositivo. Protégelo. Se sincronizarán al reconectar esta cuenta.',
    'offline_no_pending': 'No hay vehículos locales pendientes',
    'offline_storage_error': 'Almacenamiento local inaccesible. Comprueba el almacenamiento antes de añadir más vehículos.',
    'offline_save_failed': 'No se pudo guardar localmente. Mantén el formulario abierto y reintenta.',
    'offline_access_unavailable': 'Sincronización pausada. No se pudo verificar la propiedad o suscripción.',
    'offline_manual_service': 'Introduce manualmente',
    'offline_invalid_price': 'Introduce un precio válido no negativo',
  },
  'nl': {
    'offline_transition_requires_connection':
        'Om de voertuigstatus te wijzigen is internetverbinding nodig.',
    'offline_live_stale': 'Laatst bekende gegevens.',
    'offline_drafts': 'Alleen lokale invoer. Toegang wordt voor synchronisatie gecontroleerd.',
    'stage_saved': 'Wachtende stappen {n}',
    'stage_changed': 'Bezoek gewijzigd. Controleer de status.',
    'wa_consent': 'Klant stemt in met één automatisch WhatsApp-bericht zodra de auto klaar is.',
    'offline_summary': 'Lokaal: {pending} wachtend op synchronisatie · {failed} te controleren',
    'offline_saved_locally':
        'Op dit apparaat opgeslagen. Synchronisatie zodra verbinding terug is.',
    'offline_view_pending': 'Lokale voertuigwachtrij',
    'offline_waiting_sync': 'Wacht op synchronisatie',
    'offline_duplicate_remote':
        'Dit kenteken is al actief. Controleer het bestaande voertuig.',
    'offline_duplicate_local': 'Dit kenteken staat al in de lokale wachtrij.',
    'offline_rejected': 'Server heeft de invoer geweigerd. Controleer gegevens of toegangsrechten.',
    'offline_retry': 'Opnieuw proberen',
    'offline_discard_title': 'Lokale invoer verwijderen',
    'offline_discard_message': 'Deze geweigerde lokale invoer verwijderen? Geen servergegevens worden verwijderd.',
    'offline_privacy_notice': 'Niet-verzonden voertuigen en optionele gegevens worden op dit apparaat bewaard. Beveilig het. Synchronisatie volgt zodra dit account opnieuw verbonden is.',
    'offline_no_pending': 'Geen lokale voertuigen in wachtrij',
    'offline_storage_error': 'Lokale opslag niet bereikbaar. Controleer de opslag voordat u meer voertuigen toevoegt.',
    'offline_save_failed':
        'Lokaal opslaan mislukt. Laat het formulier open en probeer opnieuw.',
    'offline_access_unavailable':
        'Synchronisatie gepauzeerd. Eigendom of abonnement niet geverifieerd.',
    'offline_manual_service': 'Handmatig invoeren',
    'offline_invalid_price': 'Voer een geldige, niet-negatieve prijs in',
  },
};
