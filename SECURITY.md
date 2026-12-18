# Security

## Report a vulnerability

If the repository offers **Security → Report a vulnerability**, use it to contact the maintainers privately. Otherwise, use a private contact listed on the repository owner’s profile. If no private channel is listed, request one in a public issue without describing the vulnerability.

Include the app version or commit, macOS version, relevant settings, the expected behavior and steps to reproduce with synthetic data. Remove API keys, personal file paths, meeting titles, real audio and transcripts from any attachments.

## Protect your data

- For offline dictation and meetings in 1.8, select Nano and wait for **Ready**. Audio stays local even if transcription fails. Meeting recovery requires the original provider. Synced export folders may upload Markdown transcripts. History and clipboard managers can still retain sensitive content.
- Enter your OpenAI key in **Settings** with **OpenAI** selected. The trash button beside **API key saved** deletes the local Keychain entry after confirmation. If you suspect exposure, revoke the key in your OpenAI account and create a replacement.
- Use a non-synced meeting folder if audio and transcripts must stay out of cloud storage. In OpenAI mode, Diktat sends audio to OpenAI even with local history off. Only dictations include custom vocabulary.
- Check the target field before dictating sensitive text. Automatic paste uses the system clipboard. Clipboard managers may retain copies.
- Review [data and costs](README.md#data-and-costs) before sharing logs, backups or a folder containing meeting exports.
