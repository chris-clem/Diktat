# Security

## Report a vulnerability

If the repository offers **Security → Report a vulnerability**, use it to contact the maintainers privately. Otherwise, use a private contact listed on the repository owner’s profile. If no private channel is listed, request one in a public issue without describing the vulnerability.

Include the app version or commit, macOS version, relevant settings, the expected behavior and steps to reproduce with synthetic data. Remove API keys, personal file paths, meeting titles, real audio and transcripts from any attachments.

## Protect your data

- Enter your OpenAI key in **Settings → OpenAI**. **Remove Key…** deletes the local Keychain entry after confirmation. If you suspect exposure, revoke the key in your OpenAI account and create a replacement.
- Use a non-synced meeting folder if audio and transcripts must stay out of cloud storage. Diktat sends audio and vocabulary to OpenAI for transcription even with local history off.
- Check the target field before dictating sensitive text. Automatic paste uses the system clipboard. Clipboard managers may retain copies.
- Review [data and costs](README.md#data-and-costs) before sharing logs, backups or a folder containing meeting exports.
