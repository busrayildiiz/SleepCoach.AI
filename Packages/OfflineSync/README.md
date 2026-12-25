# OfflineSync

Bağımsız Swift prototipi. Bu dizinde `swift test` çalıştırılır. Uygulama hedefi paketi yerel bağımlılık olarak içerir. Otomatik ağ aktarımı yoktur. Yalnızca sentetik uyku başlangıcı ve sabah uyanışı örnekleri desteklenir.

- Her hesap ve bebek çifti için tek yazarlı bir Replica ve ayrı Checkpoint kullanın. Aynı depoyu kullanan kopyaları paralel çalıştırmayın. Yerel görünüm, son sunucu görüntüsüne bekleyen işlemler uygulanarak hesaplanır.
- Bağlantı döndüğünde sync çağrılır. Sunucu işlemleri kimlik ve içerik üzerinden tekilleştirir. Kesilen tur aynı işlem kimlikleriyle yeniden denenir. Her başarılı değişiklik kayıt sürümünü bir artırır.
- Farklı kayıtlar ayrı işlenir. Aynı kayda çakışan düzenlemelerde records yerel öneriyi, serverVersions ise sunucu sürümünü gösterir. resolve ile açık seçim yapılır. Sunucuda silinen kayıt eski sürümden geri getirilemez.
- Yeni cihaz boş bir depoyla başlar. Yetkili sunucu görüntüsünü indirir. Eski cihazın gönderilmemiş değişiklikleri o cihazda kalır.

## Şifreli kasa

Uygulama katmanında `try store.offlineReplica(for: scope)` ile açılır. `VaultSyncCheckpoint`, her hesap ve profil için ayrı bir `offlineSync_v1` anahtarında bekleyen işlemleri, sunucu sürümlerini ve çakışmaları birlikte saklar. Kayıtlar mevcut kasanın AES-GCM şifrelemesini kullanır. Eski bir kopyanın yazması veya kasa yeniden açıldıktan sonra gelen yanıt, diskteki durumu değiştiremez. Kilit ve hesap değişiminde çağıran katman devam eden görevleri iptal edip bellekteki Replica örneklerini bırakmalıdır.

`VaultSyncCheckpointTests` geçici dosya ve sentetik anahtar ile kasa bağlantısını sınar. Paketin kendi testlerinde dosya örneği sadece sentetik veri içindir. Test sunucusu tek süreçte çalışır. Gerçek ağ ve hesap doğrulaması bağlı değildir. Mevcut uyku ve uyanış dizilerine dokunulmaz. Üretim öncesinde tam kayıt ve kaynak bilgisi, gözlem yazımıyla ortak işlem, artımlı indirme ve uygulama yaşam döngüsü bağlantısı gerekir.
