// Penerima pemberitahuan pembayaran Lynk.id. Pasang di Supabase > Edge Functions dengan nama: lynk-webhook
// "Verify JWT" harus DIMATIKAN, karena yang memanggil adalah Lynk.id. Keasliannya diperiksa lewat tanda tangan di bawah.
// Secret yang dibutuhkan: LYNK_MERCHANT_KEY (tampil di Lynk.id setelah alamat webhook disimpan).

const jawab = (status: number, isi: unknown) =>
  new Response(JSON.stringify(isi), { status, headers: { "Content-Type": "application/json" } });

function kunciServer(): string {
  const lama = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (lama) return lama;
  try {
    const semua = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    return semua.default ?? (Object.values(semua)[0] as string) ?? "";
  } catch {
    return "";
  }
}

async function kirimKeDatabase(p: unknown) {
  const kunci = kunciServer();
  const headers: Record<string, string> = { "Content-Type": "application/json", apikey: kunci };
  if (kunci.startsWith("eyJ")) headers.Authorization = "Bearer " + kunci;
  const r = await fetch(Deno.env.get("SUPABASE_URL") + "/rest/v1/rpc/cbt_terima_lynk", {
    method: "POST",
    headers,
    body: JSON.stringify({ p }),
  });
  if (!r.ok) throw new Error("Database menjawab " + r.status + ": " + (await r.text()).slice(0, 300));
  return await r.json();
}

const catat = (jenis: string) => kirimKeDatabase({ catat: jenis }).catch((e) => console.error(e.message));

async function sha256(teks: string): Promise<string> {
  const b = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(teks));
  return [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
}

function sama(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let beda = 0;
  for (let i = 0; i < a.length; i++) beda |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return beda === 0;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return jawab(200, { ok: true, pesan: "Penerima Lynk.id aktif" });
  const teks = await req.text();
  if (teks.length > 200_000) return jawab(413, { ok: false });
  // deno-lint-ignore no-explicit-any
  let p: any;
  try {
    p = JSON.parse(teks);
  } catch {
    return jawab(400, { ok: false });
  }

  const m = p?.data?.message_data ?? {};
  const ref = String(m.refId ?? m.ref_id ?? "");
  const total = m.totals?.grandTotal ?? m.totals?.grand_total ?? "";
  // Tombol "Test URL" di Lynk.id mengirim pesan tanpa data pesanan: cukup dicatat, tidak pernah membuat akun
  if (!ref) {
    await catat("TES");
    return jawab(200, { ok: true });
  }

  const kunci = (Deno.env.get("LYNK_MERCHANT_KEY") ?? "").trim();
  const ttd = (req.headers.get("x-lynk-signature") ?? req.headers.get("x-signature") ?? "")
    .trim().toLowerCase().replace(/^sha256=/, "");
  const ekor = ref + String(p?.data?.message_id ?? "") + kunci;
  // Angka total dicoba persis seperti yang tertulis di kiriman (misalnya 19900 atau 19900.00)
  const tertulis = teks.match(/"grand_?total"\s*:\s*"?([0-9.]+)/i)?.[1] ?? "";
  const sah = kunci !== "" && ttd !== "" &&
    (sama(ttd, await sha256(String(total) + ekor)) || sama(ttd, await sha256(tertulis + ekor)));
  if (!sah) {
    console.warn(!kunci ? "LYNK_MERCHANT_KEY belum diisi" : !ttd ? "Tanda tangan tidak dikirim" : "Tanda tangan tidak cocok");
    await catat(kunci ? "DITOLAK" : "TANPA_KUNCI");
    return jawab(401, { ok: false });
  }

  try {
    await kirimKeDatabase(p);
    return jawab(200, { ok: true });
  } catch (e) {
    console.error((e as Error).message);
    return jawab(500, { ok: false });
  }
});
