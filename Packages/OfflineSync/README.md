# OfflineSync

Bağımsız Swift prototipi. Bu dizinde `swift test` çalıştırılır. Uygulama hedefi paketi yerel bağımlılık olarak içerir. Otomatik gönderim yalnızca Debug şemasındaki sentetik test kasasında etkindir. Sentetik gündüz ve gece uykuları, bağlı uyanık aralar ve sabah uyanışları desteklenir.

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

Yenileme istek öncesinde son 60 saniyede veya ilk 401 yanıtında yapılır. Arka planda zamanlayıcı çalışmaz. Eşzamanlı çağrılar tek yenileme bekler. Sunucu geçersiz yenileme tokenını açıkça bildirdiğinde oturum temizlenir. Çıkış diğer cihazları etkilemez. Oturum açıldığında bekleyen sentetik test işlemleri denetlenir. Gerçek kullanıcı arayüzü ve hesap silme ayrıca ele alınacak.

## Şifreli test kasasını Supabase ile eşitleme

Debug, yalnızca `sleepcoach-dev` ve Test 7'de paylaşılan sentetik profil için tasarlandı. Xcode'da iki ortam değişkeninin etkin olduğu şemadan başlatın. Ayarlar → Supabase · Kalıcı test oturumu bölümünü kullanın.

1. Anne ile oturum açın. İnterneti kapatın. Kayıt daha önce doğrulandıysa “Aynı kaydı tekrar kuyruğa al” seçeneğini kullanın. Boş kasada “30 dk uykuyu kuyruğa ekle” seçeneğini kullanın. Tekrar denemede aynı kimlik ve içerik yeni işlem kimliğiyle gönderilir. Sürüm bir artabilir.
2. “Gönderilmeyi bekliyor” mesajından sonra en az 30 saniye çevrimdışı kalın. İnterneti açın. Eşitleme düğmesine dokunmadan “Otomatik eşitleme tamamlandı · Sürüm …” satırını kontrol edin. Bu satır aynı oturumdaki son otomatik sonucu gösterir. Başka bir sekmeye geçseniz de uygulama ön plandayken gönderim devam eder. “Kasa durumunu göster” yalnızca son yerel durumu okur.
3. Yeniden başlatma testi için ilk adımı tekrarlayın. Uygulamayı kapatın. İnterneti açıp aynı şemayla Xcode'dan başlatın. Ayarlar açılmadan da kuyruk kontrol edilir. Kasa durumunda sunucu kaydının doğrulandığını kontrol edin.
4. Xcode'dan ikinci bir simülatör başlatıp baba hesabıyla kalıcı oturum açın. Her iki uygulamayı ön planda tutun. İlk indirmeden sonra iki cihazda aynı sürümü görmelisiniz. Anne cihazında “Aynı kaydı tekrar kuyruğa al” seçeneğine dokunun. Baba cihazına dokunmadan sonraki kontrolde aynı yeni sürümü bekleyin. Süre değişmez. Yabancı hesapta erişim reddedilmelidir.

Uygulama ön plana geldiğinde, kalıcı girişte ve kuyruğa eklemede eşitleme başlar. Ön planda başarılı her kontrolden 15 saniye sonra kuyruk boş olsa bile sc_snapshot yeniden çağrılır. Bu işlem test profilinin tüm kayıtlarını indirir. Değişmeyen sonuç için kasa yeniden yazılmaz. Bu sıklık yalnızca sentetik Debug testi içindir. Yeni bir işlem kuyruğa eklendiğinde periyodik bekleme kesilir. NWPathMonitor bildirimi gelmese bile eşitleme denenir. Sunucuya ulaşılamazsa bekleme 2 saniyeden başlayarak 60 saniyeye kadar ikiye katlanır. Bağlantının geldiği bildirilirse devam eden bekleme kesilir ve gönderim hemen denenir. Ağ durumu değiştiğinde sürmekte olan istek iptal edilmez. Erişim reddi ve sürüm çakışması tekrarlı denemeyi durdurur. Çıkış veya arka plana geçiş devam eden otomatik görevi iptal eder. Sonraki girişte veya ön plana dönüşte yalnızca geçerli hesabın kuyruğu açılır. Uygulama kapalıyken gönderim yapılmaz.

Kasa dosyası ve cihaz anahtarı proje, hesap ve profil bazında ayrılır. Çıkış kuyruktaki veriyi silmez. Gönderim yalnızca sabit kimlikli sentetik uykuya izin verir. Sunucudaki farklı bir süre otomatik olarak ezilmez. Silme işareti veya test kapsamı dışındaki bir kayıt için seçim sunulmaz. Sunucu profil görüntüsünden yalnızca test kaydı bu kasanın şifreli Replica durumunda tutulur. Test kaydı Supabase'de kalır. Ana uygulamanın uyku geçmişi ve eski kayıtlar bu denemeye dahil değildir.

### Farklı süreleri karşılaştırma

1. Aynı sürümde ve bekleyen işlemi olmayan iki simülatörde 30 dakikalık test uykusunu doğrulayın. İnterneti kapatın.
2. Annede 45, babada 60 dakika seçin. İkisinde de “Süreyi … dk olarak kuyruğa al” düğmesine basın. “Kasa durumunu göster” ile her cihazda kendi süresini ve bekleyen işlemi doğrulayın.
3. İnterneti açın. İlk kabul edilen işlem sürümü bir artırır. Diğer cihazda iki süre görünür ve otomatik eşitleme seçim bekler. Uygulama yeniden açılsa da yerel düzenleme korunur.
4. Sunucudaki süreyi korursanız sürüm artmaz. Cihazdaki süreyi gönderirseniz başarılı gönderimle sürüm bir kez daha artar. Karar sırasında sunucu değişirse güncel değerlerle tekrar karşılaştırma yapılır. İki süre zaten aynıysa seçim gerekmez.
5. Her iki cihazda da aynı süre ve sürümü kontrol edin. Denemeyi tekrar etmek için tek cihazdan 30 dakikayı kuyruğa alıp her iki cihazın eşitlenmesini bekleyin.
