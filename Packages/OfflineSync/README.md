# OfflineSync

Bağımsız Swift prototipi. Bu dizinde `swift test` çalıştırılır. Uygulama hedefi paketi yerel bağımlılık olarak içerir. Otomatik ağ aktarımı yoktur. Sentetik gündüz ve gece uykuları, bağlı uyanık aralar ve sabah uyanışları desteklenir.

- Her hesap ve bebek çifti için tek yazarlı bir Replica ve ayrı Checkpoint kullanın. Aynı depoyu kullanan kopyaları paralel çalıştırmayın. Yerel görünüm, son sunucu görüntüsüne bekleyen işlemler uygulanarak hesaplanır.
- Bağlantı döndüğünde sync çağrılır. Sunucu işlemleri kimlik ve içerik üzerinden tekilleştirir. Kesilen tur aynı işlem kimlikleriyle yeniden denenir. Her başarılı değişiklik kayıt sürümünü bir artırır.
- Farklı kayıtlar ayrı işlenir. Aynı kayda çakışan düzenlemelerde records yerel öneriyi, serverVersions ise sunucu sürümünü gösterir. resolve ile açık seçim yapılır. Sunucuda silinen kayıt eski sürümden geri getirilemez.
- Yeni cihaz boş bir depoyla başlar. Yetkili sunucu görüntüsünü indirir. Eski cihazın gönderilmemiş değişiklikleri o cihazda kalır.

## Şifreli kasa

Uygulama katmanında `try store.offlineReplica(for: scope)` ile açılır. `VaultSyncCheckpoint`, her hesap ve profil için ayrı bir `offlineSync_v1` anahtarında bekleyen işlemleri, sunucu sürümlerini ve çakışmaları birlikte saklar. Kayıtlar mevcut kasanın AES-GCM şifrelemesini kullanır. Eski bir kopyanın yazması veya kasa yeniden açıldıktan sonra gelen yanıt, diskteki durumu değiştiremez. Kilit ve hesap değişiminde çağıran katman devam eden görevleri iptal edip bellekteki Replica örneklerini bırakmalıdır.

`VaultSyncCheckpointTests` geçici dosya ve sentetik anahtar ile kasa bağlantısını sınar. Paketin kendi testlerinde dosya örneği sadece sentetik veri içindir. Test sunucusu tek süreçte çalışır. Bu sunucu testlerinde gerçek ağ ve hesap doğrulaması kullanılmaz. Üretim öncesinde gözlem kaynağı ve gece–sabah bağlantılarını taşıma, artımlı indirme ve uygulama yaşam döngüsü bağlantısı gerekir.

## Kayıt kuyruğu

Yalnızca yalıtılmış deneme kasasında `SecureDataStore(files: files, keys: keys, observationQueue: .init(scope: scope))` kullanın. Paylaşılan uygulama kasasında bu seçenek kapalıdır. Aynı kapsamı her açılışta yeniden sağlayın.

- `SleepRecordPersistence` ve `DailyWakeRecordPersistence` üzerinden kaydetme, düzenleme ve silme işlemleri önceki diziyle karşılaştırılır. Değişmeyen geçmiş otomatik aktarılmaz. Uyku ve ara arasındaki UUID bağı korunur. Kuyrukta bulunmayan eski bir uykuya yeni ara eklemek için önce o uykunun açıkça taşınması gerekir.
- Kayıt dizisi ve kuyruk aynı şifreli dosya değişiminde yazılır. Yerel yazım sonrasında `offlineReplica(for:)` ile güncel kopyayı açın. Bekleyen uyanış işlemi varsa tamamlanmasını bekleyin.
- Sunucuya gönderim kayıt bazındadır. Eklerken önce uyku, silerken önce ara işlenir. Sunucu tarafında çoklu kayıt işlemi ve geri yüklenen verilerin uygulama dizilerine yazılması bu prototipin kapsamı dışındadır.

## Supabase geliştirme bağlantısı

`SupabaseTransport` e-posta ve parola ile tek oturum açar. Uygulama oturumu diske yazmaz veya otomatik yenilemez. `profiles()`, `snapshot(scope:)` ve `apply(_:scope:)` için Supabase Auth ve public RPC uçlarını kullanır. İstemci hesap kimliğini giriş yanıtından alır. `sc_apply` işlem kimliğini tekrar denemelerde korur ve silme için açık JSON null gönderir. PT409 sürüm çakışmasıdır. Yetki, ağ veya beklenmeyen yanıt hatalarında Replica kuyruğu korunur. Oturum kapanınca istemciyi bırakın.

### iOS üzerinde sentetik hesap kontrolü

1. Yalnızca `sleepcoach-dev` projesini ve sentetik test hesaplarını kullanın. Xcode'da BabySleepTracker için yerel, paylaşılmayan bir şema kopyası açın. Run → Arguments → Environment Variables bölümünde iki değişkeni etkinleştirin.
   - `SC_SUPABASE_REF` için Project URL içindeki 20 karakterli proje kodunu girin. https ve alan adı eklemeyin.
   - `SC_SUPABASE_PUBLISHABLE_KEY` için Settings → API Keys ekranındaki `sb_publishable_` ile başlayan anahtarı girin. Yönetici anahtarı, veritabanı parolası veya kullanıcı parolası eklemeyin.
2. Debug derlemesinde Ayarlar → Supabase · Geliştirme bölümüne gidin. Test hesabını seçin ve o hesaba ait parolayı yalnızca bu ekrana girin. Düğmeye basılana kadar bağlantı başlamaz.
3. Anne ve baba için Test 10'daki 75 dakikalık uykunun üçüncü sürümü ve sahiplik bilgisi doğrulanır. Yabancı hesapta profil listesinde hedef olmamalı ve doğrudan okuma HTTP 403 ile 42501 döndürmelidir. Kayıt değişmişse denetim başarısız olur. Her denemede yalnızca ilgili oturum kapatılmaya çalışılır. Ağ kesilirse sunucu çıkışı garanti edilemez.
4. Bu kontrol yalnızca okur. Yerel kasayı açmaz ve cihaz kayıtlarını göndermez. Debug dışında ekran yoktur. Gerçek hesap akışı, kalıcı oturum yönetimi ve kasa aktarımı bu aşamada devre dışıdır.

Paket dizininde `swift test` gerçek ağa çıkmadan sentetik HTTP yanıtlarıyla çalışır.

## Kalıcı test oturumu

Debug sürümünde aynı iki ortam değişkeniyle Ayarlar → Supabase · Kalıcı test oturumu bölümünü kullanın. İlk bağlantı testi ayrı kalır ve yalnızca kendi kısa süreli oturumunu kapatır.

1. Anne hesabıyla “Oturumu bu cihazda aç” düğmesine dokunun. “Oturumu doğrula” ile profil sayısını kontrol edin. Mevcut test verisinde anne ve babanın birer, yabancı hesabın sıfır profili var.
2. Uygulamayı tamamen kapatıp aynı Xcode şemasıyla yeniden çalıştırın. Ayarlar açıldığında Keychain denetlenir. Parola girmeden “Oturumu doğrula” ile sunucu kontrolünü tekrarlayın.
3. İnterneti kapatıp tekrar deneyin. Bağlantı hatası oturumu silmez. Bağlantı dönünce tekrar doğrulayın.
4. Çıkış yapıp uygulamayı yeniden açın. Giriş alanı görünmeli. Çevrimdışı çıkışta yerel kayıt silinir ancak sunucu oturumunun iptali garanti edilmez.

Uygulama proje başına tek SupabaseSession kullanır. Keychain öğesi yalnızca kilidi açık bu cihazdan erişilebilir ve iCloud ile eşitlenmez. Hesap kimliği, geçerlilik süresi ve iki token birlikte güncellenir. Parola saklanmaz. Kayıtlı hesap tek başına erişim kanıtı değildir.

Yenileme istek öncesinde son 60 saniyede veya ilk 401 yanıtında yapılır. Arka planda zamanlayıcı çalışmaz. Eşzamanlı çağrılar tek yenileme bekler. Sunucu geçersiz yenileme tokenını açıkça bildirdiğinde oturum temizlenir. Çıkış diğer cihazları etkilemez. Bu ekran yerel kasayı açmaz, kayıtları eşitlemez. Gerçek kullanıcı arayüzü ve hesap silme ayrıca ele alınacak.

## Şifreli test kasasını Supabase ile eşitleme

Debug, yalnızca `sleepcoach-dev` ve Test 7'de paylaşılan sentetik profil için tasarlandı. Xcode'da iki ortam değişkeninin etkin olduğu şemadan başlatın. Ayarlar → Supabase · Kalıcı test oturumu bölümünü kullanın.

1. Anne ile oturum açın. İnterneti kapatın ve “30 dk uykuyu kuyruğa ekle” düğmesine dokunun. Bu adım ağa çıkmaz. Uygulamayı durdurup Xcode'dan yeniden başlatın. “Kasa durumunu göster” bekleyen kaydı göstermeli.
2. “Test kaydını eşitle” düğmesine basın. Ekranda kalın. Bağlantı hatasında 2, 4 ve 8 saniye aralıklarla üç ek deneme yapılır. İnterneti açın. Denemeler bittiyse tekrar eşitleyin. “30 dakika · Sunucu kaydı şifreli kasada.” mesajını bekleyin.
3. Çıkış yapıp baba hesabıyla oturum açın. İlk kez kullanılan baba kasası boş olmalı. Kuyruğa eklemeden “Test kaydını eşitle” düğmesine basın. Aynı mesajı bekleyin. İnterneti kapatın ve yeniden başlattıktan sonra “Kasa durumunu göster” ile yerel kopyayı kontrol edin.
4. Yabancı hesapla eşitleme erişim reddi vermeli. Erişim reddi otomatik denenmez. Yerel durum son başarılı eşitlemeyi gösterir ve güncel sunucu yetkisini kanıtlamaz.

Kasa dosyası ve cihaz anahtarı proje, hesap ve profil bazında ayrılır. Çıkış kuyruktaki veriyi silmez. Gönderim yalnızca sabit kimlikli sentetik uykunun ilk sürümüne izin verir. Tekrarlanan testler ikinci kayıt oluşturmaz. Sunucudaki farklı değer veya silme işareti ezilmez. Sunucu profil görüntüsünden yalnızca test kaydı bu kasanın şifreli Replica durumunda tutulur. Test kaydı Supabase'de kalır. Ana uygulamanın uyku geçmişi, eski kayıtlar ve arka planda sürekli eşitleme bu denemeye dahil değildir.
