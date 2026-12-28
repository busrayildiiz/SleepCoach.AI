# Bebek kayıtları için buluta geçiş

**Settings → Privacy & data → Cloud & Family** ekranı yerel profilin eşitleme, aile paylaşımı ve geri yükleme durumunu gösterir. Ekranı açmak sayımı başlatmaz veya profil kimliği oluşturmaz. Gerçek profiller için buluta aktarım kapalıdır.

## Kimlik ve kayıtlar

Uyku ve sabah uyanış kayıtları şifrelenmiş yerel kasada tutulur. UserDefaults, görünüm ve yönlendirme gibi tercihlerde kullanılır. Kasa açıldığında değişen `generation`, eski ekrandan gelen işlemleri engeller. Bu koruma devam eder.

Kullanıcı **Review local records** düğmesine dokunduğunda `prepareCloudMigration(.reviewLocally(generation: ...))`, tamamlanmış yerel profil için kasada bir kez `babyProfileID_v1` oluşturur. Bu rastgele kimlik yeniden açılışta korunur ve profil silindiğinde kaldırılır. Profil kimliği tek başına hesap sahipliğini kanıtlamaz. Başka bir cihazdaki aynı bebeği eşleştirmek için yetkilendirilmiş hesap bağlantısı gerekir.

Ön inceleme uykuları, uyanık araları ve sabah uyanışlarını ayrı ayrı sayar. Okunamayan veya yinelenen kimlikli kayıtlar ve devam eden uyanış düzeltmeleri incelemeyi durdurur. Kayıtlar değiştirilmez. Bu sayım veri aktarımına izin vermez. AI Coach izni de bulut yedekleme izni sağlamaz.

## Sıradaki kararlar

1. Tek ebeveyn için yedekleme ve geri yükleme mi, birden çok bakım veren arasında eşitleme mi gerektiğini netleştir. Sağlayıcıyı cihaz desteği, erişim denetimi, veri bölgesi, silme ve geri yükleme gereksinimleriyle seç.
2. Gerçek hesap doğrulaması ve her profil için sunucu tarafında yetki denetimi kur. Hesap değişikliği, izin iptali ve hesap silme akışlarını test et.
3. Hesap doğrulaması ve profil yetkisi hazır olduğunda Ayarlar’a bağımsız aktarım onayı ekle. İlk kapsamı uyku, ara ve uyanış kayıtlarıyla sınırla. Günlük cevapları ve plan geçmişi için ayrı karar al. Şifreli kasanın tamamını göndermekten kaçın.
4. Yapay verilerle kesintili aktarımı, tekrar denemeyi, çakışmaları ve silinen kayıtların geri gelmemesini test et. Kimlikleri, bağlı kayıtları, gözlem zamanlarını ve kaynak bilgisini koru. Geri yüklemeyi doğrulamadan yerel verileri silme.
