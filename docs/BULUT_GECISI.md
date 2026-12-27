# Bebek kayıtları için buluta geçiş

`cloud-profile-sync` dalındaki ilk adım, cihazda çalışan bir ön incelemedir. Uygulama henüz bir bulut sağlayıcısına bağlanmaz. Ön incelemeyi başlatan bir ekran da eklenmedi.

## Kimlik ve kayıtlar

Uyku ve sabah uyanış kayıtları şifrelenmiş yerel kasada tutulur. UserDefaults, görünüm ve yönlendirme gibi tercihlerde kullanılır. Kasa açıldığında değişen `generation`, eski ekrandan gelen işlemleri engeller. Bu koruma devam eder.

Kullanıcı incelemeyi seçtiğinde çağrılacak `prepareCloudMigration(.reviewLocally(generation: ...))`, tamamlanmış yerel profil için kasada bir kez `babyProfileID_v1` oluşturur. Bu rastgele kimlik yeniden açılışta korunur ve profil silindiğinde kaldırılır. Profil kimliği tek başına hesap sahipliğini kanıtlamaz. Başka bir cihazdaki aynı bebeği eşleştirmek için yetkilendirilmiş hesap bağlantısı gerekir.

Ön inceleme uyku kayıtlarını (uyanık aralar dahil) ve sabah uyanışlarını sayar. Okunamayan veya yinelenen kimlikli kayıtlar ve devam eden uyanış düzeltmeleri incelemeyi durdurur. Kayıtlar değiştirilmez. Bu sayım veri aktarımına izin vermez. AI Coach izni de bulut yedekleme izni sağlamaz.

## Sıradaki kararlar

1. Tek ebeveyn için yedekleme ve geri yükleme mi, birden çok bakım veren arasında eşitleme mi gerektiğini netleştir. Sağlayıcıyı cihaz desteği, erişim denetimi, veri bölgesi, silme ve geri yükleme gereksinimleriyle seç.
2. Gerçek hesap doğrulaması ve her profil için sunucu tarafında yetki denetimi kur. Hesap değişikliği, izin iptali ve hesap silme akışlarını test et.
3. Ayarlar’a kapsam ön izlemesi ve bağımsız aktarım onayı ekle. İlk kapsamı uyku, ara ve uyanış kayıtlarıyla sınırla. Günlük cevapları ve plan geçmişi için ayrı karar al. Şifreli kasanın tamamını göndermekten kaçın.
4. Yapay verilerle kesintili aktarımı, tekrar denemeyi, çakışmaları ve silinen kayıtların geri gelmemesini test et. Kimlikleri, bağlı kayıtları, gözlem zamanlarını ve kaynak bilgisini koru. Geri yüklemeyi doğrulamadan yerel verileri silme.
