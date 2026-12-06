# leader-of-gemini

[English](README.md)

Claude'un proje yöneticisi, araştırmacı ve kontrolör olarak yönettiği; Gemini'nin (Antigravity CLI `agy`) kodu yazdığı bir Claude Code skill'i.

## Nasıl Çalışır

```text
  Kullanıcı
   │  (şartname ve onaylar)
   ▼
 Claude Code (Yönetici / Araştırmacı / Kontrolör)
   ├── araştırma notları yazar (.ai/research/*.md)
   ├── CHANNEL.md üzerinden faz görevleri verir (send.ps1)
   ├── Gemini'yi çalıştırır (run-gemini.ps1 ──► agy -p)
   │                                           │
   │                                    Gemini kodu ve testleri yazar,
   │                                    commit atar, CHANNEL.md'ye raporlar
   │                                           ▼
   └── diff'i inceler, kontrolleri çalıştırır (check.ps1), tarayıcı/çalışma anında doğrular
       └── ✅ APPROVED (sonraki faz) veya 🔧 CHANGES REQUESTED (düzeltme turu)
```

## Özellikler

- **Yönetici / geliştirici döngüsü:** Claude şartnameyi, faz görevlerini ve kabul kriterlerini belirler; Gemini kodu yazar, test eder, commit atar ve tek bir yapılandırılmış kanal (`CHANNEL.md`) üzerinden raporlar.
- **Kodlamaya hazır araştırma notları:** Claude bilinmeyen API'leri, kütüphane sürümlerini ve tasarım ölçülerini önceden araştırıp `.ai/research/*.md` dosyalarına yazar; Gemini tahmin yürütmez.
- **Yerleşik inceleme araçları:** `check.ps1` (diff özeti, test/lint/risk taraması, asset boyutları, HTTP durumları), `responsive-check.mjs` (Playwright duyarlı tasarım kontrolü), `collage.ps1`, `schema-diff.php`, `text-compare.mjs` ve `detect-project.ps1`.
- **Çoklu hesap kota rotasyonu:** Bir hesap kotaya takıldığında Windows Credential Manager'daki kendi Google hesap profilleriniz arasında otomatik geçiş yapar; tüm hesaplar doluysa açılış saatine kadar bekler.
- **Ağ kopmasından kurtarma:** Çalışma sırasında bağlantı koparsa `run-gemini.ps1` geri gelmesini bekler ve Gemini'yi kaldığı yerden sürdürür.
- **Hesaba göre model yedeği:** Etkin hesapta seçili model yoksa Gemini o hesaptaki en yakın modelle çalışır; seçili modelin olduğu bir hesaba dönülünce yeniden ona geçer.
- **Sohbet başı onay sorusu:** `SessionStart` hook'u her yeni sohbetin başında kullanıcının kendi dilinde bu projede `leader-of-gemini` kullanılıp kullanılmayacağını sorar; ilgisiz sohbetlere kendiliğinden girmez.
- **İzin korkulukları:** `agy` için izin/yasak kurallarını (`templates/agy-settings.json`) birleştirir ve mevcut ayarlarınızı bozmadan gerekli Claude Code izin kuralları ile hook'u ekler.

## Gereksinimler

- **İşletim sistemi:** Windows 10 / 11
- **Araçlar:** Claude Code, [Antigravity CLI (`agy`)](https://antigravity.google/docs/cli/install) + Google hesabı/hesapları, Git
- **İsteğe bağlı:** Node.js (duyarlı/metin script'leri için), PHP (`schema-diff.php` için), Playwright Chromium (`npx -y playwright install chromium`)

## Kurulum

Claude Code'a şu tek cümleyi yapıştırın:

```text
Install this skill: https://github.com/takaotr/leader-of-gemini
```

Claude [INSTALL.md](INSTALL.md) adımlarını izler; depoyu klonlar, `scripts/install.ps1` dosyasını çalıştırır, Google hesaplarınıza tarayıcı üzerinden giriş yaptırır ve varsayılan Gemini modelini seçmenize yardımcı olur.

Kurulumu istediğiniz zaman doğrulamak için:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\install.ps1" -Check
```

## Kullanım

- Proje klasörünüzde yeni bir Claude Code sohbeti açın ve kullanıcının dilinde sorulan başlangıç sorusuna (ör. `"Use leader-of-gemini in this project?"`) **Evet** yanıtını verin — veya Claude'dan açıkça `leader-of-gemini` düzenini kullanmasını isteyin.
- Claude `scripts/init-project.ps1` ile projede `.ai/`, `CHANNEL.md`, `PROJECT.md` ve `GEMINI.md` dosyalarını kurar ve geliştirme döngüsünü yönetir.
- **Güncelleme:**
  ```powershell
  git -C "$HOME\.claude\skills\leader-of-gemini" pull
  powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\install.ps1"
  ```

## Komutlar

| Komut | İşlev |
|---|---|
| `/add-google-account` | Gemini kota rotasyonu için bir veya daha fazla Google hesap profili ekler |
| `/remove-google-account` | Kayıtlı yerel Google hesap profillerinden birini kaldırır |
| `/change-gemini-model` | Kalıcı Gemini modelini seçer veya `agy` varsayılanına sıfırlar |

## Yapılandırma

`run-gemini.ps1` model öncelik sırası:

1. `-Model` parametresi
2. `LEADER_OF_GEMINI_MODEL` ortam değişkeni
3. `/change-gemini-model` ayarı (`%LOCALAPPDATA%\leader-of-gemini\config.json`)
4. `agy` varsayılanı (`--model` verilmez)

Kullanılabilir model kimliklerini görmek için `agy models` (veya `model.ps1 list`) çalıştırabilirsiniz.

Her hesapta her model bulunmaz. `run-gemini.ps1` her çalıştırmadan önce etkin hesabın `agy models` listesine bakar. Seçili model yoksa en yakın modeli kullanır: aynı efor seviyesi, sıradaki model ailesi (örneğin `gemini-4-neon-xhigh` → `gemini-4-hydrogen-xhigh`) ve logda bir `MODEL:` satırı yazar. `agy` modeli yine reddederse çalıştırma bir kez `agy` varsayılanıyla tekrarlanır.

## Güvenlik Modeli

- `agy`, `~/.gemini/antigravity-cli/settings.json` içinde `toolPermission: "always-proceed"` ve `permissions.deny` listesiyle çalışır.
- **Bu ayar geneldir:** kurulumdan sonra bu bilgisayardaki *her* `agy` oturumu (yalnız bu skill'inkiler değil) yasak listesi dışındaki komutları onay sormadan çalıştırır. Kurulum, değiştirmeden önce dosyanın yedeğini alır (`settings.json.backup-<timestamp>`).
- **Bu düzen bir korkuluktur (emniyet kemeri), kum havuzu (sandbox) değildir.** İzin verilen `php`, `node`, `composer`, `npm`, `git` gibi araçlar kullanıcı hesabınızın yetkileriyle çalışır.
- Sık commit atın, sırları repoya veya `CHANNEL.md`'ye koymayın; güvenmediğiniz kod tabanlarında ayrı bir Windows kullanıcısı veya sanal makine (VM) kullanın.

## Çoklu Hesap Notu

- **Yalnız kendi Google hesaplarınız** içindir.
- Kimlik bilgileri Windows Credential Manager içinde (`gemini:antigravity` ve `agy-account:*`) kalır. Profil geçişi kayıtlar arasında doğrudan kopyalama yapar; belirteçler dosyaya, ekrana ya da ağa çıkmaz.
- Doğrulama isteyen hesap otomatik atlanır; tarayıcıda doğrulayıp `/add-google-account` ile yeniden ekleyin.

## Kaldırma

Diğer Claude ve `agy` ayarlarınıza dokunmadan bu skill'in izin kurallarını, `SessionStart` hook'unu ve komut skill'lerini kaldırmak için:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\leader-of-gemini\scripts\install.ps1" -Uninstall
```

İsteğe bağlı elle temizlik:
- Kayıtlı hesap profillerini `account.ps1 remove -Name <label_or_number>` ile silebilirsiniz.
- `$HOME\.claude\skills\leader-of-gemini` klasörünü silebilirsiniz.

## Proje Yapısı

```text
SKILL.md                  Çekirdek skill akışı
INSTALL.md                Claude Code için adım adım kurulum rehberi
README.md / README.tr.md  Belgeler (EN / TR)
LICENSE                   MIT Lisansı
commands/                 Komut skill'leri (/add-google-account, /remove-google-account, /change-gemini-model)
reference/                Ayrıntılı referans rehberleri (review.md, troubleshooting.md, permissions.md)
templates/                Proje ve agy şablonları (GEMINI.md, CHANNEL.md, PROJECT.md, agy-settings.json)
scripts/                  Kurulum, orkestrasyon, hesap/model ve inceleme script'leri
tests/                    Otomatik test paketi (syntax-test.ps1, permission-test.mjs, account-test.ps1, model-test.ps1, install-test.ps1, channel-test.ps1, rotation-test.ps1)
```

## Katkı

Hata bildirimleri ve pull request'ler için: `https://github.com/takaotr/leader-of-gemini`. Değişiklik göndermeden önce tüm testlerin geçtiğini doğrulayın:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\syntax-test.ps1
node tests\permission-test.mjs
powershell -NoProfile -ExecutionPolicy Bypass -File tests\account-test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\model-test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\install-test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\channel-test.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tests\rotation-test.ps1
```

## Lisans

[MIT](LICENSE)
