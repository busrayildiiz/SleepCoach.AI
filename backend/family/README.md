# Aile erişimi için yerel prototip

Bu deney Supabase Auth ile uyumlu PostgreSQL yetkilerini sınar. Node.js 24 ile bu dizinde `npm ci --ignore-scripts` ve ardından `npm test` çalıştırılır. Testler bellekte geçici bir PGlite veritabanı açar. Her test kendi sentetik verisiyle başlar. Veritabanı bağlantısı, servis hesabı ve API anahtarı gerekmez.

## Hesap ve profil

Kimlik sağlayıcısının doğruladığı hesabın UUID'si `auth.uid()` üzerinden alınır. Testlerde bu işlev ve `auth.users` taklit edilir. Test oturumu değiştirme kodu yalnızca test sürecine aittir. İstemciye doğrudan SQL bağlantısı veya yönetici anahtarı verilmez.

1. Profil sahibi `create_profile` çağrısına yerel babyProfileID_v1 değerini verir. Mevcut kimlik çakışırsa profil üzerine yazılmaz. Cihaz değişiminde giriş sonrası `profiles` sorgusu erişilebilir profilleri döndürür.
2. Sahip `invite_parent` ile kayıtlı ikinci hesabı davet eder. Davet 24 saat geçerlidir. Tekrar davet eski kodu geçersiz kılar. Alıcı kendi `invites` listesinden `accept_invite` çağırır. Kabul öncesi kayıtlara erişemez.
3. Her iki ebeveyn `events` okuyabilir. `save_event` oluştururken 0, düzeltirken okunan revision değerini bekler. Çakışmada son sürüm yeniden okunmalı ve iki düzenleme karşılaştırılmalıdır.
4. Sahip `revoke_parent` ile daveti veya üyeliği kaldırır. Erişimi kaldırmak ortak kayıtları silmez. Önceden cihaza indirilmiş kopyaların temizlenmesi ayrı istemci çalışması gerektirir.

## Sınırlar

`family.sql` yerel deney içindir. Gerçek hesap kaydı ve oturum doğrulaması, güvenli alıcı seçimi, iOS ile sunucu bağlantısı, çevrimdışı kuyruk ve veri taşıma bağlı değildir. Test olayları yalnızca tür, zaman ve sürüm içerir. Tam uyku ve uyanış modeli için [veri sözleşmesine](../../docs/BULUT_VERI_SOZLESMESI.md) bakın. Gerçek veriyi bu tablolara aktarmayın.

Yayından önce gerçek kimlik sağlayıcısı ile yetki politikaları, eşzamanlı işlemler, istek sınırları, hesap silme ve sahiplik devri ayrı doğrulanmalıdır. Tek bağlantılı testler eşzamanlılık kanıtı sağlamaz.

## iOS üzerinde örnek akış

Debug derlemesinde Settings → Developer Preview → Family sharing ekranını açın. Swift modeli bellekte çalışır ve PostgreSQL deneyinden bağımsızdır. Ekran Release derlemesine dahil edilmez.

1. Parent A ile Create sample baby seçin. Add sample nap ile örnek kayıt oluşturun.
2. Invite Parent B seçin. Parent C hesabına geçerek davet ve kayıt görünmediğini kontrol edin.
3. Parent B ile daveti kabul edin. Örnek uykuyu kontrol edip Add sample morning wake seçin.
4. Parent A hesabına dönün, bebeği tekrar seçin ve iki kaydı doğrulayın. Remove Parent B ile erişimi kaldırın.
5. Parent B hesabının artık bebeği göremediğini doğrulayın. Reset demo yalnızca örnek verileri temizler.

Hesap değişikliğinde seçili profil sıfırlanır. Ayarlar görünümü bellekten kaldırıldığında örnek veriler kaybolabilir. Bu akış cihazlar arası senkronizasyonu sınamaz.
