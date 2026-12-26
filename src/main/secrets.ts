import { safeStorage } from 'electron';
import { Storage } from './storage';

export interface SecretStore {
  get(key: string): string | null;
  set(key: string, value: string): void;
  remove(key: string): void;
}

/** All secrets are encrypted using the macOS Keychain-backed Electron safeStorage. */
export class KeychainSecrets implements SecretStore {
  constructor(private readonly storage: Storage) {}
  get(key: string): string | null {
    const value=this.storage.setting('secret.'+key);
    if (!value) return null;
    if (!safeStorage.isEncryptionAvailable()) throw new Error('Keychain is unavailable');
    return safeStorage.decryptString(Buffer.from(value,'base64'));
  }
  set(key: string, value: string): void {
    if (!safeStorage.isEncryptionAvailable()) throw new Error('Keychain is unavailable; secret not saved');
    this.storage.setSetting('secret.'+key,safeStorage.encryptString(value).toString('base64'));
  }
  remove(key: string): void { this.storage.removeSetting('secret.'+key); }
}
