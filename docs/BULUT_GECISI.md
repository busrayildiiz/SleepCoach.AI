# Bebek kayıtları için buluta geçiş

**Settings → Cloud sync → Review local records** ile cihazdaki kayıtlar incelenebilir. Ekranı açmak sayımı başlatmaz, profil kimliği oluşturmaz ve ağ isteği göndermez. Gerçek profillerde bulut eşitlemesi kapalıdır.

## Kimlik ve kayıtlar

Uyku ve sabah uyanış kayıtları şifrelenmiş yerel kasada tutulur. UserDefaults, görünüm ve yönlendirme gibi tercihlerde kullanılır. Kasa açıldığında değişen `generation`, eski ekrandan gelen işlemleri engeller. Bu koruma devam eder.

Kullanıcı incelemeyi seçtiğinde `prepareCloudMigration(.reviewLocally(generation: ...))`, tamamlanmış yerel profil için kasada bir kez `babyProfileID_v1` oluşturur. Bu rastgele kimlik yeniden açılışta korunur ve profil silindiğinde kaldırılır. Profil kimliği tek başına hesap sahipliğini kanıtlamaz. Başka bir cihazdaki aynı bebeği eşleştirmek için yetkilendirilmiş hesap bağlantısı gerekir.

Ön inceleme uykuları, uyanık araları ve sabah uyanışlarını ayrı sayar. Fotoğraflar, profil ayrıntıları, günlük yanıtları, planlar ve AI yazışmaları kapsam dışındadır. Okunamayan veya yinelenen kimlikli kayıtlar ve devam eden uyanış düzeltmeleri incelemeyi durdurur. Kayıtlar değiştirilmez. Sayım ve AI Coach izni, buluta aktarım izni vermez.

## Ayarlar ve bulut hesabı

Bu sürümde **Cloud & Family** ekranı hesap bağlantısını, aktarım iznini, aile erişimini ve yeni cihazda geri yüklemenin kullanılabilirliğini açıklar. **Delete All Local Data** yalnızca bu cihazdaki verileri siler. Geliştirme sürümündeki aile demosu örnek hesaplarla çalışır.

[BUS-74](https://linear.app/busrakalay/issue/BUS-74) dalında oturum, profil seçimi, davetler, erişim iptali, çevrimdışı kuyruk, çakışma çözümü ve yetkili profilleri geri yükleme ayrı test hesaplarıyla sınırlıdır. Bu hesaplara yerel ön inceleme verisi verilmez.

## Sıradaki kararlar

1. Gerçek kullanıcı girişi, çıkışı ve hesap değişiminde profil ve kasa ayrımını doğrula. Her profil için sunucuda aktif üyelik denetimi yap.
2. Paylaşılan profillerde sahiplik devri, aileden ayrılma ve hesap silme kurallarını netleştir. Hesap silme için yeniden kimlik doğrulaması iste.
3. Doğrulanmış hesap ve aktif profil üyeliği sağlandığında Ayarlar’a bağımsız aktarım onayı ve iptali ekle. İlk kapsamı uyku, ara ve uyanış kayıtlarıyla sınırla. Şifreli kasanın tamamını göndermekten kaçın.
4. Yapay verilerle kesintili aktarımı, tekrar denemeyi, çakışmaları ve silinen kayıtların geri gelmemesini test et. Kimlikleri, bağlı kayıtları, gözlem zamanlarını ve kaynak bilgisini koru. Geri yüklemeyi doğrulamadan yerel verileri silme.
