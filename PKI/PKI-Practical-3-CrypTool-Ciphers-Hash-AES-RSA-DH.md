# CrypTool: Practical Steps (CentOS / RHEL)

---

## Step 1: Install & Start

```bash
# Install EPEL & Snap
sudo dnf install -y epel-release
sudo dnf install -y snapd

# Enable Snap and create symlink
sudo systemctl enable --now snapd.socket
sudo ln -s /var/lib/snapd/snap /snap

# Install CrypTool and launch
sudo snap install cryptool
cryptool &
```

---

## Step 2: Caesar Cipher

1. `File` → `New`
2. Type: `WELCOME TO DITISS`
3. `Encrypt/Decrypt` → `Symmetric (classic)` → `Caesar / ROT-13`
4. Enter Key: `3` → Click **Encrypt**
5. Select the new ciphertext window
6. `Encrypt/Decrypt` → `Symmetric (classic)` → `Caesar / ROT-13`
7. Enter Key: `3` → Click **Decrypt**

---

## Step 3: Vigenère Cipher

1. `File` → `New`
2. Type 3 to 4 lines of English text
3. `Encrypt/Decrypt` → `Symmetric (classic)` → `Vigenère`
4. Enter Key: `CDAC` → Click **Encrypt**
5. Select the new ciphertext window
6. `Encrypt/Decrypt` → `Symmetric (classic)` → `Vigenère`
7. Enter Key: `CDAC` → Click **Decrypt**

---

## Step 4: Frequency Analysis (Break Cipher)

1. Select a long Caesar ciphertext window
2. `Analysis` → `Tools for Analysis` → `Histogram`
3. Find the tallest bar (in English, the most common letter is `E`)
4. Count the shift between the tallest letter and `E` to get the key
5. **Auto-break Caesar:** `Analysis` → `Symmetric Encryption (classic)` → `Ciphertext only` → `Caesar`
6. **Auto-break Vigenère:** `Analysis` → `Symmetric Encryption (classic)` → `Ciphertext only` → `Vigenère`

---

## Step 5: Hash & Avalanche Effect

1. `File` → `New`
2. Type: `Welcome to DITISS`
3. `Indiv. Procedures` → `Hash` → `Hash Demonstration`
4. Select `SHA-256` and note the hash value
5. Change one character: `Welcome to DITISS` → `Welcome to DITISs`
6. Observe that the entire hash changes completely

---

## Step 6: AES Encryption & Visualization

**Encrypt & Decrypt:**
1. `File` → `New` → Type a secret message
2. `Encrypt/Decrypt` → `Symmetric (modern)` → `Rijndael (AES)`
3. Enter a key (hex or password) → Click **Encrypt**
4. Select the ciphertext window → `Encrypt/Decrypt` → `Symmetric (modern)` → `Rijndael (AES)`
5. Enter the same key → Click **Decrypt**

**Visualize Rounds:**
1. `Indiv. Procedures` → `Visualization of Algorithms` → `AES` → `Rijndael Animation`
2. Step through: `SubBytes` → `ShiftRows` → `MixColumns` → `AddRoundKey`

---

## Step 7: RSA Key Generation & Encryption

1. `Indiv. Procedures` → `RSA Cryptosystem` → `RSA Demonstration`
2. Enter two prime numbers: $p = 11$, $q = 13$
3. Click **Generate** (displays Public Key $(n, e)$ and Private Key $d$)
4. Type a message → Click **Encrypt** *(uses Public Key)*
5. Click **Decrypt** *(uses Private Key — original message returns)*

---

## Step 8: Digital Signature

1. `File` → `New` → Type: `Approved by DITISS`
2. `Digital Signatures/PKI` → `Sign Message`
3. Select Hash: `SHA-256` and Method: `RSA`
4. Select or create a key → Click **Sign**
5. **Verify valid file:** `Digital Signatures/PKI` → `Extract Signature` → Click **Verify** *(Succeeds)*
6. Edit 1 character in the signed text
7. **Verify tampered file:** `Digital Signatures/PKI` → `Extract Signature` → Click **Verify** *(Fails)*

---

## Step 9: Diffie-Hellman Key Exchange

1. `Indiv. Procedures` → `Protocols` → `Diffie-Hellman Demonstration`
2. Enter public prime $p = 23$ and generator $g = 5$
3. Enter Alice's secret $a = 6$ and Bob's secret $b = 15$
4. Click to calculate public values: $A = g^a \bmod p$ and $B = g^b \bmod p$
5. Exchange $A$ and $B$
6. Calculate shared secret: verify both get the exact same value ($B^a \bmod p = A^b \bmod p$)

---

## Quick Viva Answers

* **Why is Caesar weak?** Only 25 possible keys, and letter frequencies remain unchanged.
* **Why is Vigenère better?** The key repeats, hiding single-letter frequencies (though still breakable).
* **Symmetric vs. Asymmetric:** Symmetric uses 1 shared key and is fast (AES); Asymmetric uses public/private keys and is slower (RSA).
* **Is a hash encryption?** No—there is no key and it cannot be reversed; it only checks data integrity.
* **Avalanche effect:** Changing a single character completely alters the resulting hash.
* **Sign vs. Verify:** The **private key** signs; the **public key** verifies.
* **Diffie-Hellman purpose:** Lets two parties agree on a shared secret over an insecure network without transmitting the secret itself.
