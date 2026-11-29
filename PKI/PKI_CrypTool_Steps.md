# CrypTool: Practical Steps

CrypTool 1 (a Windows program that runs on Linux through Wine). Menu names below are for CrypTool 1. If a menu item is named slightly differently in your version, look in the same menu.

---

## Step 1: Install and start

```bash
sudo apt update
sudo apt install -y snapd
sudo snap install cryptool

# start it (or open it from the application menu)
cryptool
```

---

## Step 2: Caesar cipher: encrypt and decrypt

1. File → New (opens an empty text window)
2. Type: `WELCOME TO DITISS`
3. Encrypt/Decrypt → Symmetric (classic) → Caesar / ROT-13
4. Key: `3` (or any letter) → Encrypt
5. A new window shows the ciphertext
6. Click the ciphertext window → Encrypt/Decrypt → Symmetric (classic) → Caesar / ROT-13 → same key → Decrypt
7. The original text comes back

---

## Step 3: Vigenère cipher: encrypt and decrypt

1. File → New → type a long English text (at least 3 to 4 lines)
2. Encrypt/Decrypt → Symmetric (classic) → Vigenère
3. Key: `CDAC` → Encrypt
4. Click the ciphertext window → Encrypt/Decrypt → Symmetric (classic) → Vigenère → same key → Decrypt

---

## Step 4: Break the cipher with frequency analysis

1. Open the Caesar ciphertext window from Step 2 (use a longer text for a clear result)
2. Analysis → Tools for Analysis → Histogram (letter frequency)
3. Note the tallest bar: in English the most common letter is `E`
4. The shift between the tallest ciphertext letter and `E` is the Caesar key
5. Or use: Analysis → Symmetric Encryption (classic) → Ciphertext only → Caesar → the key is found automatically
6. For Vigenère: Analysis → Symmetric Encryption (classic) → Ciphertext only → Vigenère

---

## Step 5: Hash: one character changes everything

1. File → New → type: `Welcome to DITISS`
2. Indiv. Procedures → Hash → Hash Demonstration
3. Choose the hash function: SHA-256 (or SHA-1, MD5)
4. Note the hash value
5. Change one character in the text (for example `DITISS` → `DITISs`)
6. The hash changes completely (avalanche effect)

---

## Step 6: AES: encrypt, decrypt and see the steps

**Encrypt and decrypt**
1. File → New → type a message
2. Encrypt/Decrypt → Symmetric (modern) → Rijndael (AES)
3. Enter the key (hex or password) → Encrypt
4. Click the ciphertext window → same menu → same key → Decrypt

**See the steps**
1. Indiv. Procedures → Visualization of Algorithms → AES
2. Choose Rijndael Animation or Rijndael Inspector
3. Step through the rounds: SubBytes, ShiftRows, MixColumns, AddRoundKey

---

## Step 7: RSA: generate keys, encrypt, decrypt

1. Indiv. Procedures → RSA Cryptosystem → RSA Demonstration
2. Choose two prime numbers `p` and `q` (small primes for the demo)
3. Click Generate: public key (`n`, `e`) and private key (`d`) are shown
4. Enter a message (as numbers or text)
5. Encrypt: uses the public key
6. Decrypt: uses the private key, the original message comes back

---

## Step 8: Digital signature

1. File → New → type a message
2. Digital Signatures/PKI → Sign Message
3. Choose the hash function (SHA-256) and the signature method (RSA)
4. Select or create a key (private key signs)
5. Sign: a signed document is created
6. Verify: Digital Signatures/PKI → Extract Signature (or the verify option) uses the public key
7. Change the message and verify again: verification fails

---

## Step 9: Diffie-Hellman key exchange

1. Indiv. Procedures → Protocols → Diffie-Hellman Demonstration
2. Enter the public values `p` (prime) and `g`
3. Choose Alice's secret number `a` and Bob's secret number `b`
4. Click to calculate: Alice's public value `A = g^a mod p`, Bob's public value `B = g^b mod p`
5. They exchange `A` and `B`
6. Both calculate the same shared secret `B^a mod p = A^b mod p`

---

## Quick answers for the viva

| Question | Answer |
|---|---|
| Why is Caesar weak? | Only 25 keys, and letter frequency stays the same |
| Why is Vigenère better? | The key repeats, so one letter maps to many; it is still breakable |
| Symmetric vs asymmetric | Symmetric: one shared key, fast (AES). Asymmetric: public and private key, slow (RSA) |
| Is a hash encryption? | No, there is no key and it cannot be reversed; it only detects changes |
| Why change one character? | To show the avalanche effect: a tiny change gives a completely different hash |
| What signs and what verifies? | The private key signs, the public key verifies |
| What does Diffie-Hellman do? | Two users agree on a shared secret without ever sending it |
