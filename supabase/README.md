# SleepCoach için Supabase geliştirme şeması

Hedef, Frankfurt'taki `sleepcoach-dev` projesidir. Migration dosyaları gerçek kullanıcı, test hesabı veya örnek kayıt oluşturmaz. iOS bağlantısı DEBUG sürümünde sentetik profillerle sınırlıdır. Otomatik dağıtım yoktur.

## Yerel deneme

Depo kökünden Docker ile `bash supabase/tests/run-local.sh` çalıştırın. İlk çalıştırmada PostgreSQL 17 Alpine görüntüsü gerekir. Betik ağ bağlantısı ve dış portu olmayan geçici bir veritabanı açar, Supabase rollerini, auth.users ve auth.uid() işlevini taklit eder. Şemayı boş veritabanına kurar, erişim kontrollerini ve iki bağlantının aynı kayda yazmasını sınar. Çıkışta konteyneri kaldırır. **tests/ altındaki dosyaları Supabase SQL Editor'da çalıştırmayın.**

## Mevcut geliştirme projesi

BUS-74 kontrolünde `sleepcoach-dev` migration geçmişinde yalnızca `20261227182648_bus_65_membership.sql` kayıtlıydı. İlk üç dosyanın oluşturduğu tablolar ve işlevler de mevcut. **Bu projede dört dosyayı yeniden çalıştırmayın.** Yeni dağıtımdan önce gerçek şema ile migration geçmişini karşılaştırın. Salt okunur `verify.sql` altı tablo ve on RPC için erişimi denetler. Bu kontrol tek başına migration geçmişinin eksiksiz olduğunu göstermez.

## Boş geliştirme projesi için kurulum

1. Yalnızca geliştirme projesinde olduğumuzu doğrulayın. Hedefte mevcut sleepcoach şeması, public.sc_* işlevleri veya önceki migration geçmişi varsa önce karşılaştırın. Eski family.sql yerel prototipini kurmayın.
2. SQL Editor ile kurulumda migrations klasöründeki dosyaları zaman damgasına göre ayrı ayrı, her birini bir kez çalıştırın. Her dosya tek işlemde uygulanır. Hata olursa durun ve son başarılı adımı kaydedin. SQL Editor, Supabase CLI migration geçmişini kendiliğinden doldurmaz. CLI yolunu seçersek aynı dosyaları ayrıca elle uygulamayın.
3. verify.sql salt okunurdur. Altı tablo ve on işlev beklenir. Tüm ok değerlerini doğrulayın. Data API'de public şemasını kullanın. sleepcoach şemasını dışarı açmayın.
4. Gerçek Supabase Auth ve Data API ile yalnızca test hesaplarında erişim, oturum iptali ve senkronizasyonu yeniden sınayın. Gizli anahtarları istemciye veya Git'e koymayın. Gerçek kayıt aktarımı ayrı bir karardır.

## Erişim ve eşitleme

Tablolarda RLS açıktır. Doğrudan istemci erişimini varsayılan olarak reddeder. Yalnızca authenticated rolüne açık public.sc_* işlevleri, güvenilen migration sahibinin yetkileriyle çalıştığı için erişim kararını her çağrıda kendileri verir. Kullanıcı kimliği auth.uid() üzerinden alınır. Profil sahibinin hesabı, sahip olduğu profil dururken silinemez.

| İşlevler | Kullanım |
|---|---|
| sc_create_profile, sc_profiles | Yerel profil UUID'siyle oluşturma ve erişilebilir profilleri listeleme. sc_profiles her profil için profile_id, is_owner ve membership_id döndürür. |
| sc_invite, sc_invitations, sc_accept | Kayıtlı hesap UUID'sine özel 24 saatlik tek kullanımlık davet. Yenilemek öncekini geçersiz kılar. |
| sc_members, sc_remove_parent | Sahip erişimi yönetir. İkinci ebeveyn kendi üyeliğinden ayrılabilir. |
| sc_apply, sc_snapshot | Her iki ebeveynin ekleme, düzeltme, silme ve tam görüntü okuması. |
| sc_delete_profile | Yalnızca sahip. Paylaşılan geçmişi de siler. Eski cihazlardan yeniden oluşturmayı engellemek için profil UUID'si saklanır. |

### Yazma işlemleri ve üyelik

`sc_apply(p_profile, p_operation, p_record, p_base, p_value, p_membership)` çağrısında profil sahibi için `p_membership` boş (NULL) bırakılabilir. Davetli ebeveyn, işlemi kuyruğa aldığı sıradaki `membership_id` değerini göndermelidir. Sunucu bu kimliği oturumdaki hesap ve profil ile karşılaştırır. Erişim kaldırılıp yeniden verildiğinde üyelik kimliği değişir. Eski işlemi yeni kimlikle göndermeyin. Eski kuyruğu ayırın ve yetkili kaydı yeniden yükleyin.

 İlk sürüm 0 ile gönderilir. Silmek için p_value açıkça null gönderilir. Aynı işlemi aynı kimlik ve aynı içerikle tekrarlayın. Başarılı işlem yeni sürümü döndürür. PT409 yanıtında revision_conflict ile missing_sleep ve attached_breaks hatalarını ayırın. Önce uykuyu, sonra bağlı araları ekleyin. Silme sırası tersidir. Her çağrı tek kayıtlık işlemdir.

Tek gözlem tablosu, profil içinde tüm kayıt türlerinde ortak UUID alanı sağlar. nap, nightSleep, awakeBreak ve morningWake alanları OfflineSync ile uyumludur. Zamanlar Swift Date referansı olan 2001-01-01 UTC'den itibaren saniyedir. sc_snapshot, küçük harfli kayıt UUID'lerinden revision ve value içeren nesnelere eşleme döndürür. İstemci anahtarları UUID olarak ayrıştırmalıdır. Silme işaretlerini atlamayın.

## Üretim öncesi sınırlar

Auth hesabı silme için yeniden doğrulama ve güvenilen sunucu tarafında Admin API akışı gerekir. Migration bu işlemi otomatikleştirmez. Hesap devri, yedeklerin ve işlem özetlerinin saklama süreleri, davet sınırları, hesap keşfine karşı koruma ve KVKK/GDPR değerlendirmesi henüz tamamlanmadı. Tam görüntünün boyutu büyümeden artımlı okuma tasarlanmalı. Gözlem kaynağı ve gece–sabah bağlantıları için ayrıca veri sözleşmesi gerekir.
