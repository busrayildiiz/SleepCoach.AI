# OfflineSync

Bağımsız Swift prototipi. Bu dizinde `swift test` çalıştırılır. Uygulama hedefi paketi yerel bağımlılık olarak içerir. Otomatik ağ aktarımı yoktur. Sentetik gündüz ve gece uykuları, bağlı uyanık aralar ve sabah uyanışları desteklenir.

- Her hesap ve bebek çifti için tek yazarlı bir Replica ve ayrı Checkpoint kullanın. Aynı depoyu kullanan kopyaları paralel çalıştırmayın. Yerel görünüm, son sunucu görüntüsüne bekleyen işlemler uygulanarak hesaplanır.
- Bağlantı döndüğünde sync çağrılır. Sunucu işlemleri kimlik ve içerik üzerinden tekilleştirir. Kesilen tur aynı işlem kimlikleriyle yeniden denenir. Her başarılı değişiklik kayıt sürümünü bir artırır.
- Farklı kayıtlar ayrı işlenir. Aynı kayda çakışan düzenlemelerde records yerel öneriyi, serverVersions ise sunucu sürümünü gösterir. resolve ile açık seçim yapılır. Sunucuda silinen kayıt eski sürümden geri getirilemez.
- Yeni cihaz boş bir depoyla başlar. Yetkili sunucu görüntüsünü indirir. Eski cihazın gönderilmemiş değişiklikleri o cihazda kalır.

## Şifreli kasa

Uygulama katmanında `try store.offlineReplica(for: scope)` ile açılır. `VaultSyncCheckpoint`, her hesap ve profil için ayrı bir `offlineSync_v1` anahtarında bekleyen işlemleri, sunucu sürümlerini ve çakışmaları birlikte saklar. Kayıtlar mevcut kasanın AES-GCM şifrelemesini kullanır. Eski bir kopyanın yazması veya kasa yeniden açıldıktan sonra gelen yanıt, diskteki durumu değiştiremez. Kilit ve hesap değişiminde çağıran katman devam eden görevleri iptal edip bellekteki Replica örneklerini bırakmalıdır.

`VaultSyncCheckpointTests` geçici dosya ve sentetik anahtar ile kasa bağlantısını sınar. Paketin kendi testlerinde dosya örneği sadece sentetik veri içindir. Test sunucusu tek süreçte çalışır. Gerçek ağ ve hesap doğrulaması bağlı değildir. Üretim öncesinde gözlem kaynağı ve gece–sabah bağlantılarını taşıma, artımlı indirme ve uygulama yaşam döngüsü bağlantısı gerekir.

## Kayıt kuyruğu

Yalnızca yalıtılmış deneme kasasında `SecureDataStore(files: files, keys: keys, observationQueue: .init(scope: scope))` kullanın. Paylaşılan uygulama kasasında bu seçenek kapalıdır. Aynı kapsamı her açılışta yeniden sağlayın.

- `SleepRecordPersistence` ve `DailyWakeRecordPersistence` üzerinden kaydetme, düzenleme ve silme işlemleri önceki diziyle karşılaştırılır. Değişmeyen geçmiş otomatik aktarılmaz. Uyku ve ara arasındaki UUID bağı korunur. Kuyrukta bulunmayan eski bir uykuya yeni ara eklemek için önce o uykunun açıkça taşınması gerekir.
- Kayıt dizisi ve kuyruk aynı şifreli dosya değişiminde yazılır. Yerel yazım sonrasında `offlineReplica(for:)` ile güncel kopyayı açın. Bekleyen uyanış işlemi varsa tamamlanmasını bekleyin.
- Sunucuya gönderim kayıt bazındadır. Eklerken önce uyku, silerken önce ara işlenir. Sunucu tarafında çoklu kayıt işlemi ve geri yüklenen verilerin uygulama dizilerine yazılması bu prototipin kapsamı dışındadır.
