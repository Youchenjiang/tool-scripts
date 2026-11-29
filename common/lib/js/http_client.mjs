/**
 * Shared HTTP fetch helper with exponential backoff retry for Node.js scripts.
 */

export async function fetchWithRetry(url, options = {}, retries = 3, delayMs = 800) {
    let lastError;
    for (let attempt = 0; attempt <= retries; attempt++) {
        try {
            const res = await fetch(url, options);
            if (!res.ok) {
                throw new Error(`HTTP ${res.status} ${res.statusText}`);
            }
            return res;
        } catch (err) {
            lastError = err;
            if (attempt < retries) {
                await new Promise((r) => setTimeout(r, delayMs * (attempt + 1)));
            }
        }
    }
    throw lastError;
}
