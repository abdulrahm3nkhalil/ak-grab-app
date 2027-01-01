# The signature rule

Every APK published for AK Grab is signed with the release keystore, and its certificate is checked
before the upload, from the APK itself.

- The certificate's SHA-256 fingerprint must be
  `11:CD:5C:1F:2E:31:CC:EE:11:39:43:27:16:7B:D5:2F:0F:08:72:78:FC:4C:7F:2C:EE:F1:9A:66:D2:78:F0:DA`
  (subject `C=EG, O=AK Grab, CN=AK Grab`).
- A CI artifact is never published, however green the run is. CI debug-signs; a debug-signed APK
  cannot install over a release-signed one and would reach a follower as "package conflicts with an
  existing package".
- If a build comes out with any other certificate, that is a stop: nothing is uploaded and it is
  reported before it goes anywhere near a release.

How to check, from the APK alone:

    unzip -o app.apk 'META-INF/*.RSA'
    openssl pkcs7 -inform DER -in META-INF/AKGRAB.RSA -print_certs -out /tmp/c.pem
    openssl x509 -in /tmp/c.pem -noout -fingerprint -sha256

Checked on 30 Dec 2026: 4.0.0, 4.0.1, 4.0.2, 4.0.3 and the 4.1.0 asset all carry this fingerprint,
so an install-over from any of them to a 4.1.0 signed with the release keystore is possible.
