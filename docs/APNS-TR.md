# Caregiver Update için APNs geliştirme kurulumu

Bu kurulum yalnızca Debug, fiziksel iPhone ve `sleepcoach-dev` içindir. Üretim ve TestFlight için ayrı bir yapılandırma gerekir. Testlerde yalnızca sentetik uyku kayıtları kullanın.

## 1. Apple Developer’da bildirim yetkisini açın

1. [Apple Developer hesabınıza](https://developer.apple.com/account/resources/identifiers/list) girin. Ücretli Apple Developer Program üyeliği ve ilgili takımda yetki gerekir. Yönetim seçenekleri yoksa Account Holder veya Admin rolündeki birinden yardım alın.
2. Seçili takımın Team ID değerinin `2GF6Y44N8Z` olduğunu kontrol edin. Bu uygulama ve sunucudaki imza bu takım için yapılandırıldı.
3. **Certificates, Identifiers & Profiles → Identifiers → App IDs** altında `com.BabySleepTracker` kaydını seçin. Kayıt yoksa önce doğru takımı kontrol edin. Gerekirse **+ → App IDs → App → Explicit** yoluyla aynı Bundle ID’yi kaydedin.
4. **Capabilities → Push Notifications** kutusunu işaretleyin. **Save → Confirm** ile kaydedin. Anahtar tabanlı APNs için ayrıca SSL sertifikası oluşturmanız gerekmez.

## 2. APNs imzalama anahtarını alın

1. [Keys](https://developer.apple.com/account/resources/authkeys/list) sayfasına geçin. Takımda kullanılabilir bir Sandbox anahtarı varsa ve güvenli kopyası elinizdeyse onu kullanabilirsiniz. Mevcut bir anahtarı iptal etmek diğer uygulamaların bildirimlerini durdurabilir.
2. Yeni anahtar için **+** seçin. Ad olarak `SleepCoach Dev APNs` yazın. **Apple Push Notifications service (APNs)** seçeneğini işaretleyin.
3. **Configure** görünüyorsa **Sandbox** seçin. Konu kısıtlaması sunuluyorsa **Topic Specific** ile `com.BabySleepTracker` uygulamasını seçin. **Save → Continue → Register** adımlarını izleyin.
4. **Key ID** değerini kaydedin. Bu 10 karakterlik kimlik Team ID’den farklıdır. **Download** ile `AuthKey_XXXXXXXXXX.p8` dosyasını indirin. Apple bu indirmeye yalnızca bir kez izin verir. Dosyayı güvenli bir yerde saklayın.

## 3. İki gizli değeri Supabase’e ekleyin

1. [sleepcoach-dev → Edge Functions → Secrets](https://supabase.com/dashboard/project/hdhjnkyqazwspuxodaku/functions/secrets) ekranını açın.
2. **Add new secret** veya **Add another** ile iki ayrı satır ekleyin.
3. İlk satıra ad olarak `APNS_KEY_ID`, değer olarak Apple’ın verdiği Key ID’yi girin.
4. İkinci satıra ad olarak `APNS_PRIVATE_KEY` yazın. İndirilen dosyayı Mac’te düz metin düzenleyiciyle açın. `-----BEGIN PRIVATE KEY-----` ve `-----END PRIVATE KEY-----` satırları dahil içeriğin tamamını kopyalayıp değer kutusuna yapıştırın. Tırnak veya dosya yolu eklemeyin.
5. **Save** seçin. Anahtarı sohbete, Git’e, iOS projesine veya ekran görüntüsüne koymayın. İşlev yeniden dağıtılmadan yeni değerleri okuyabilir.

## 4. Xcode ve iki iPhone ile doğrulayın

1. Xcode’da `BabySleepTracker.xcodeproj` dosyasını açın. **Targets → BabySleepTracker → Signing & Capabilities** bölümünde Debug için doğru takımı ve **Automatically manage signing** seçimini kontrol edin. Debug cihaz derlemesinde `CaregiverDebug.entitlements` dosyası `aps-environment = development` kullanır. İmzalama hatası alırsanız Apple’daki App ID yetkisini ve geliştirme profilini yenileyin.
2. Uygulamayı iki fiziksel iPhone’a Debug olarak kurun. Her iki cihazda da **Settings → Smart Reminders → Caregiver Update** ekranına girin.
3. İki farklı test hesabıyla giriş yapın. Birinci cihazda profil oluşturun. İkinci cihazın hesap kimliğini kullanarak davet gönderin. İkinci cihazda daveti kabul edip aynı profili seçin.
4. Alıcıda **Silent updates** seçeneğini açın ve iOS bildirim izni verin. Gerekirse **Retry Push Setup** seçin. **Sandbox push registered. Quiet Hours synced.** mesajı sunucunun ayarları aldığını ve anahtarla imza oluşturabildiğini gösterir. Apple’ın anahtarı kabul ettiği ancak gerçek teslimatla doğrulanır.
5. Quiet Hours dışında alıcı telefonu kilitleyin. Diğer cihazın paylaşılan test ekranında **Start Nap** seçin. Alıcının Bildirim Merkezi’ni kontrol edin. Bildirim sessizdir ve ekranı uyandırmayabilir. **End Sleep** ile tekrar deneyin.
6. Alıcıda şu anı kapsayan bir Quiet Hours aralığı kaydedin. İnternet bağlantısı varken eşitlemeyi bekleyin. Tekrar uyku başlatıp bitirin. Bildirim gelmemeli. Sessiz saatleri kapatınca önceki olaylar gönderilmemeli.
7. Erişimi kaldırın ve yeni bir kayıtla eski alıcıya bildirim gitmediğini kontrol edin.

Telefon çevrimdışıyken değiştirilen saatler, saat dilimi ve bildirim tercihleri sunucuya ulaşana kadar önceki ayarlar geçerlidir. iOS Odak ve bildirim özeti sunum zamanını etkileyebilir. Bildirimler sistem tarafından gösterilir. Paylaşılan kayıtlar uygulama tekrar açıldığında eşitlenir.
