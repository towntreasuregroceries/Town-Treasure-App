const SANDBOX_API_BASE = 'https://etims-api-sbx.kra.go.ke/etims-api';
const PROD_API_BASE = 'https://etims-api.kra.go.ke/etims-api';
const DEFAULT_ALLOWED_ORIGIN = 'https://towntreasuregroceries.github.io';
const MAX_OSCU_BODY_BYTES = 2 * 1024 * 1024;

function normalizeQtyUnitCd(raw) {
  const code = String(raw || '').trim().toUpperCase();
  if (!code) return 'U';
  if (code === 'KGM') return 'KG';
  if (code === 'CT') return 'BX';
  return code;
}

function clampStr(val, maxLen) {
  if (val == null) return val;
  return String(val).trim().slice(0, maxLen);
}

function resolveAllowedOrigin(request, env = null) {
  const origin = request?.headers?.get('Origin')?.trim() || '';
  if (!origin) return DEFAULT_ALLOWED_ORIGIN;
  if (origin === DEFAULT_ALLOWED_ORIGIN) return origin;
  if (
    env?.ALLOW_LOCALHOST_CORS === 'true' &&
    /^http:\/\/(?:localhost|127\.0\.0\.1)(?::\d+)?$/i.test(origin)
  ) {
    return origin;
  }
  return DEFAULT_ALLOWED_ORIGIN;
}

function jsonResponse(status, body, request = null, env = null) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Access-Control-Allow-Origin': resolveAllowedOrigin(request, env),
      'Access-Control-Allow-Headers': 'authorization, content-type',
      'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
      'Vary': 'Origin',
      'Cache-Control': 'no-store',
    },
  });
}

async function readBoundedJson(request, maxBytes = MAX_OSCU_BODY_BYTES) {
  const declaredLen = Number(request.headers.get('Content-Length') || '0');
  if (Number.isFinite(declaredLen) && declaredLen > maxBytes) {
    return { error: jsonResponse(413, { error: 'Request payload is too large.' }, request) };
  }
  if (!request.body) {
    return { error: jsonResponse(400, { error: 'Missing JSON request body.' }, request) };
  }
  const reader = request.body.getReader();
  const chunks = [];
  let total = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    if (!value) continue;
    total += value.byteLength;
    if (total > maxBytes) {
      await reader.cancel('Payload exceeds limit').catch(() => {});
      return { error: jsonResponse(413, { error: 'Request payload is too large.' }, request) };
    }
    chunks.push(value);
  }
  const out = new Uint8Array(total);
  let offset = 0;
  for (const c of chunks) {
    out.set(c, offset);
    offset += c.byteLength;
  }
  try {
    return { data: JSON.parse(new TextDecoder().decode(out)) };
  } catch (_) {
    return { error: jsonResponse(400, { error: 'Invalid JSON request body.' }, request) };
  }
}

async function authenticateSupabaseUser(request, env, fetchImpl = fetch) {
  const auth = request.headers.get('Authorization') || '';
  const match = /^Bearer\s+(.+)$/i.exec(auth.trim());
  const token = match ? match[1].trim() : '';
  if (!token) return { error: jsonResponse(401, { error: 'Missing sign-in session token.' }, request) };

  const url = (env.SUPABASE_URL || '').replace(/\/+$/, '');
  const anonKey = (env.SUPABASE_ANON_KEY || '').trim();
  const res = await fetchImpl(`${url}/auth/v1/user`, {
    headers: { Authorization: `Bearer ${token}`, apikey: anonKey },
  });
  if (!res.ok) return { error: jsonResponse(401, { error: 'Session expired. Please sign in again.' }, request) };
  const user = await res.json();
  if (!user?.id) return { error: jsonResponse(401, { error: 'Invalid user session.' }, request) };

  const allowedIds = (env.ALLOWED_OWNER_IDS || '')
    .split(',')
    .map(s => s.trim())
    .filter(Boolean);
  const allowedEmails = (env.ALLOWED_OWNER_EMAILS || '')
    .split(',')
    .map(s => s.trim().toLowerCase())
    .filter(Boolean);

  // Fail closed when neither allowlist variable is configured (CRIT-2 fix)
  if (allowedIds.length === 0 && allowedEmails.length === 0) {
    return {
      error: jsonResponse(
        503,
        { error: 'KRA eTIMS owner allowlist is not configured on this server.' },
        request,
      ),
    };
  }

  const userEmail = typeof user.email === 'string' ? user.email.trim().toLowerCase() : '';
  if (
    (allowedIds.length > 0 && !allowedIds.includes(user.id)) ||
    (allowedEmails.length > 0 && !allowedEmails.includes(userEmail))
  ) {
    return {
      error: jsonResponse(403, { error: 'Your account is not authorized to issue KRA eTIMS invoices.' }, request),
    };
  }

  const sandboxOnlyEmails = (env.SANDBOX_ONLY_EMAILS || '')
    .split(',')
    .map(s => s.trim().toLowerCase())
    .filter(Boolean);

  return {
    userId: user.id,
    email: userEmail,
    sandboxOnly: sandboxOnlyEmails.includes(userEmail),
  };
}

function enforceEnvironmentAndTinGuard(request, env, auth, tin, sandbox) {
  if (auth.sandboxOnly && sandbox !== true) {
    return jsonResponse(
      403,
      {
        error:
          'Developer monitoring account can only submit to KRA Sandbox (enable Sandbox mode) so live CEO fiscal sequences remain untouched.',
      },
      request,
    );
  }
  const pinnedTin = (env.ALLOWED_SELLER_TIN || '').trim().toUpperCase();
  if (pinnedTin && !sandbox && tin !== pinnedTin) {
    return jsonResponse(
      403,
      { error: 'Seller KRA PIN does not match the authorized company PIN for live eTIMS.' },
      request,
    );
  }
  return null;
}

function resolveCmcKey(env, sandbox) {
  if (sandbox) {
    return String(env.KRA_SANDBOX_CMC_KEY || env.KRA_CMC_KEY || '').trim();
  }
  return String(env.KRA_PROD_CMC_KEY || env.KRA_CMC_KEY || '').trim();
}

async function allocateSequentialInvcNo(env, tin, bhfId, sandbox = true) {
  if (!env.DB) return 1;
  const seqTin = sandbox ? tin : `${tin}:PROD`;
  const nowIso = new Date().toISOString();
  await env.DB.prepare(
    'INSERT INTO oscu_sequences (tin, bhf_id, next_invc_no, updated_at) VALUES (?, ?, 1, ?) ON CONFLICT(tin, bhf_id) DO NOTHING',
  )
    .bind(seqTin, bhfId, nowIso)
    .run();

  const row = await env.DB.prepare(
    'UPDATE oscu_sequences SET next_invc_no = next_invc_no + 1, updated_at = ? WHERE tin = ? AND bhf_id = ? RETURNING next_invc_no - 1 AS allocated',
  )
    .bind(nowIso, seqTin, bhfId)
    .first();

  return Number(row?.allocated ?? 1);
}

async function findIdempotentSubmission(env, envKey, tin, bhfId, trdInvcNo, rcptTyCd) {
  if (!env.DB || !trdInvcNo) return null;
  try {
    return await env.DB.prepare(
      'SELECT invc_no, cu_invoice_number, rcpt_sign, intr_data, sdc_date_time, qr_code_url, response_json FROM oscu_submissions WHERE env_key = ? AND tin = ? AND bhf_id = ? AND trd_invc_no = ? AND rcpt_ty_cd = ?',
    )
      .bind(envKey, tin, bhfId, trdInvcNo, rcptTyCd)
      .first();
  } catch (_) {
    return null;
  }
}

async function recordIdempotentSubmission(env, record) {
  if (!env.DB || !record.trdInvcNo) return;
  try {
    await env.DB.prepare(
      `INSERT INTO oscu_submissions
        (env_key, tin, bhf_id, trd_invc_no, rcpt_ty_cd, invc_no, cu_invoice_number, rcpt_sign, intr_data, sdc_date_time, qr_code_url, response_json, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT(env_key, tin, bhf_id, trd_invc_no, rcpt_ty_cd) DO NOTHING`,
    )
      .bind(
        record.envKey,
        record.tin,
        record.bhfId,
        record.trdInvcNo,
        record.rcptTyCd,
        record.invcNo,
        record.cuInvoiceNumber,
        record.rcptSign,
        record.intrData,
        record.sdcDateTime,
        record.qrCodeUrl,
        record.responseJson,
        new Date().toISOString(),
      )
      .run();
  } catch (_) {
    // Non-fatal: never block returning a valid KRA-signed receipt to the client.
  }
}

export async function handleOscuRequest(request, env, _ctx, fetchImpl = fetch) {
  const url = new URL(request.url);
  const path = url.pathname.replace(/\/+$/, '') || '/';

  if (request.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: jsonResponse(204, {}, request).headers });
  }
  if (request.method === 'GET' && path === '/health') {
    return jsonResponse(
      200,
      {
        ok: true,
        service: 'ttg-kra-oscu',
        hasCmcKey: Boolean(env.KRA_CMC_KEY || env.KRA_PROD_CMC_KEY || env.KRA_SANDBOX_CMC_KEY),
        hasSandboxCmcKey: Boolean(env.KRA_SANDBOX_CMC_KEY || env.KRA_CMC_KEY),
        hasProdCmcKey: Boolean(env.KRA_PROD_CMC_KEY || env.KRA_CMC_KEY),
        hasDb: Boolean(env.DB),
      },
      request,
    );
  }

  const auth = await authenticateSupabaseUser(request, env, fetchImpl);
  if (auth.error) return auth.error;

  function requireCmcKey(sandbox) {
    const key = resolveCmcKey(env, sandbox);
    if (!key) {
      return {
        error: jsonResponse(
          503,
          {
            error:
              'KRA OSCU key (KRA_CMC_KEY) is not added to this server yet. Initialize your OSCU device first or add your KRA GavaConnect CMC key.',
          },
          request,
        ),
      };
    }
    return { key };
  }

  if (request.method === 'POST' && path === '/oscu/customer/verify') {
    const parsed = await readBoundedJson(request);
    if (parsed.error) return parsed.error;
    const body = parsed.data;
    const tin = String(body?.tin || '').trim().toUpperCase();
    const bhfId = String(body?.bhfId || '00').trim() || '00';
    const custmTin = String(body?.custmTin || '').trim().toUpperCase();
    if (!tin || !/^[AP]\d{9}[A-Z]$/.test(custmTin)) {
      return jsonResponse(
        400,
        { error: 'Enter a valid 11-character Kenyan KRA PIN (e.g. P051234567X) to verify.' },
        request,
      );
    }
    const sandbox = body?.sandbox === true;
    const guardErr = enforceEnvironmentAndTinGuard(request, env, auth, tin, sandbox);
    if (guardErr) return guardErr;
    const keyRes = requireCmcKey(sandbox);
    if (keyRes.error) return keyRes.error;
    const cmcKey = keyRes.key;

    const base = sandbox ? SANDBOX_API_BASE : PROD_API_BASE;
    const kraRes = await fetchImpl(`${base}/selectCustomer`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', tin, bhfId, cmcKey },
      body: JSON.stringify({ tin, bhfId, custmTin }),
    });
    const kraJson = await kraRes.json();
    if (!kraRes.ok) {
      return jsonResponse(
        502,
        { error: kraJson.resultMsg || `KRA taxpayer lookup failed (HTTP ${kraRes.status}).` },
        request,
      );
    }
    if (kraJson.resultCd === '001') {
      return jsonResponse(
        200,
        {
          ok: true,
          found: false,
          sandbox,
          custmTin,
          message: sandbox
            ? 'PIN format is valid, but KRA Sandbox only holds test PINs (live verification works in Production).'
            : 'No taxpayer found on KRA for this PIN. Please double-check for typos.',
        },
        request,
      );
    }
    if (kraJson.resultCd && kraJson.resultCd !== '000') {
      return jsonResponse(
        502,
        {
          error: kraJson.resultMsg || 'KRA taxpayer lookup failed.',
          kraResponse: kraJson,
        },
        request,
      );
    }
    const list = Array.isArray(kraJson.data?.custList) ? kraJson.data.custList : [];
    const first = list[0] || kraJson.data?.info || null;
    const taxprNm = String(first?.taxprNm || first?.custNm || '').trim();
    const status = String(first?.taxprSttsCd || '').trim();
    return jsonResponse(
      200,
      {
        ok: true,
        found: Boolean(taxprNm),
        sandbox,
        custmTin,
        taxprNm,
        status,
        data: first,
      },
      request,
    );
  }

  if (request.method === 'POST' && path === '/oscu/init') {
    const parsed = await readBoundedJson(request);
    if (parsed.error) return parsed.error;
    const body = parsed.data;
    const tin = String(body?.tin || '').trim().toUpperCase();
    const bhfId = String(body?.bhfId || '00').trim() || '00';
    const dvcSrlNo = String(body?.dvcSrlNo || '').trim();
    if (!tin || !dvcSrlNo) {
      return jsonResponse(400, { error: 'Company KRA PIN and OSCU Device Serial are required.' }, request);
    }
    const sandbox = body?.sandbox === true;
    const guardErr = enforceEnvironmentAndTinGuard(request, env, auth, tin, sandbox);
    if (guardErr) return guardErr;
    const cmcKey = resolveCmcKey(env, sandbox);

    const base = sandbox ? SANDBOX_API_BASE : PROD_API_BASE;
    const kraRes = await fetchImpl(`${base}/selectInitOsdcInfo`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        ...(cmcKey ? { tin, bhfId, cmcKey } : {}),
      },
      body: JSON.stringify({ tin, bhfId, dvcSrlNo }),
    });
    const kraJson = await kraRes.json();
    if (!kraRes.ok || (kraJson.resultCd && kraJson.resultCd !== '000')) {
      return jsonResponse(
        502,
        {
          error: kraJson.resultMsg || `KRA OSCU init failed (HTTP ${kraRes.status}).`,
          kraResponse: kraJson,
        },
        request,
      );
    }
    return jsonResponse(200, { ok: true, data: kraJson.data || kraJson }, request);
  }

  if (request.method === 'POST' && path === '/oscu/items/sync') {
    const parsed = await readBoundedJson(request);
    if (parsed.error) return parsed.error;
    const body = parsed.data;
    const tin = String(body?.tin || '').trim().toUpperCase();
    const bhfId = String(body?.bhfId || '00').trim() || '00';
    const items = Array.isArray(body?.items) ? body.items : [];
    if (!tin || items.length === 0) {
      return jsonResponse(400, { error: 'Company KRA PIN and category items are required.' }, request);
    }
    const sandbox = body?.sandbox === true;
    const guardErr = enforceEnvironmentAndTinGuard(request, env, auth, tin, sandbox);
    if (guardErr) return guardErr;
    const keyRes = requireCmcKey(sandbox);
    if (keyRes.error) return keyRes.error;
    const cmcKey = keyRes.key;

    const base = sandbox ? SANDBOX_API_BASE : PROD_API_BASE;
    const synced = [];
    for (const item of items) {
      const itemCd = String(item.itemCd || '').trim();
      const itemClsCd = String(item.itemClsCd || '').trim();
      const itemNm = String(item.itemNm || '').trim();
      const taxTyCd = String(item.taxTyCd || 'A').trim();
      const kraRes = await fetchImpl(`${base}/saveItem`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', tin, bhfId, cmcKey },
        body: JSON.stringify({
          tin,
          bhfId,
          itemCd,
          itemClsCd,
          itemTyCd: '2',
          itemNm,
          itemStdNm: itemNm,
          orgnNatCd: 'KE',
          pkgUnitCd: 'NT',
          qtyUnitCd: 'KG',
          taxTyCd,
          dftPrc: 0,
          isrcAplcbYn: 'N',
          useYn: 'Y',
          regrId: 'TownTreasureApp',
          regrNm: 'Town Treasure',
          modrId: 'TownTreasureApp',
          modrNm: 'Town Treasure',
        }),
      });
      const kraJson = await kraRes.json();
      if (!kraRes.ok || (kraJson.resultCd && kraJson.resultCd !== '000')) {
        return jsonResponse(
          502,
          {
            error: kraJson.resultMsg || `KRA saveItem failed for ${itemCd}.`,
            kraResponse: kraJson,
          },
          request,
        );
      }
      if (env.DB) {
        await env.DB.prepare(
          `INSERT INTO oscu_items (tin, item_cd, item_cls_cd, item_nm, tax_ty_cd, synced_at)
           VALUES (?, ?, ?, ?, ?, ?)
           ON CONFLICT(tin, item_cd) DO UPDATE SET synced_at = excluded.synced_at`,
        )
          .bind(tin, itemCd, itemClsCd, itemNm, taxTyCd, new Date().toISOString())
          .run();
      }
      synced.push(itemCd);
    }
    return jsonResponse(200, { ok: true, synced }, request);
  }

  if (request.method === 'POST' && (path === '/oscu/sales' || path === '/oscu/credit-note')) {
    const isCreditNote = path === '/oscu/credit-note';
    const parsed = await readBoundedJson(request);
    if (parsed.error) return parsed.error;
    const body = parsed.data;
    const reqPayload = body?.saveTrnsSalesReq;
    if (!reqPayload || !reqPayload.tin || !Array.isArray(reqPayload.itemList)) {
      return jsonResponse(400, { error: 'Invalid OSCU sales invoice payload.' }, request);
    }

    const tin = String(reqPayload.tin).trim().toUpperCase();
    const bhfId = String(reqPayload.bhfId || '00').trim() || '00';
    const sandbox = body?.sandbox === true;
    const guardErr = enforceEnvironmentAndTinGuard(request, env, auth, tin, sandbox);
    if (guardErr) return guardErr;
    const keyRes = requireCmcKey(sandbox);
    if (keyRes.error) return keyRes.error;
    const cmcKey = keyRes.key;

    if (reqPayload.itemList.length === 0) {
      return jsonResponse(
        400,
        { error: 'At least one invoice item is required before submitting to KRA eTIMS.' },
        request,
      );
    }

    const envKey = sandbox ? 'sbx' : 'prod';
    const rcptTyCd = isCreditNote ? 'R' : (reqPayload.rcptTyCd || 'S');
    const trdInvcNo = String(reqPayload.trdInvcNo || '').trim();

    // Server-side idempotency guard: if this exact invoice/credit-note was
    // already signed by KRA, replay the signed receipt instead of double-reporting.
    if (trdInvcNo) {
      const existingSub = await findIdempotentSubmission(
        env,
        envKey,
        tin,
        bhfId,
        trdInvcNo,
        rcptTyCd,
      );
      if (existingSub && existingSub.cu_invoice_number && existingSub.rcpt_sign) {
        let cachedData = {};
        try {
          cachedData = JSON.parse(existingSub.response_json || '{}');
        } catch (_) {}
        return jsonResponse(
          200,
          {
            ok: true,
            idempotentReplay: true,
            invcNo: Number(existingSub.invc_no),
            cuInvoiceNumber: String(existingSub.cu_invoice_number),
            qrCodeUrl: String(existingSub.qr_code_url || ''),
            data: {
              ...cachedData,
              rcptSign: String(existingSub.rcpt_sign),
              intrData: String(existingSub.intr_data || cachedData.intrData || ''),
              sdcDateTime: String(existingSub.sdc_date_time || cachedData.sdcDateTime || ''),
            },
          },
          request,
        );
      }
    }

    let invcNo = Number(reqPayload.invcNo ?? 0);
    if (!Number.isInteger(invcNo) || invcNo <= 0) {
      invcNo = await allocateSequentialInvcNo(env, tin, bhfId, sandbox);
    }

    const normalizedItems = reqPayload.itemList.map((it) => ({
      ...it,
      qtyUnitCd: normalizeQtyUnitCd(it?.qtyUnitCd),
    }));

    const existingReceipt = reqPayload.receipt && typeof reqPayload.receipt === 'object' ? reqPayload.receipt : {};
    const sanitizedReceipt = {
      custTin: existingReceipt.custTin ?? reqPayload.custTin ?? null,
      custMblNo: existingReceipt.custMblNo ?? null,
      rcptPbctDt: existingReceipt.rcptPbctDt || reqPayload.cfmDt,
      trdeNm: clampStr(existingReceipt.trdeNm || 'Town Treasure', 20),
      adrs: clampStr(existingReceipt.adrs || 'City Park Rd', 200),
      topMsg: clampStr(existingReceipt.topMsg || 'Town Treasure', 20),
      btmMsg: clampStr(existingReceipt.btmMsg || (isCreditNote ? 'Credit Note' : 'Thank you'), 20),
      prchrAcptcYn: existingReceipt.prchrAcptcYn || 'N',
    };

    const eatToday = new Date(Date.now() + 3 * 60 * 60 * 1000)
      .toISOString()
      .slice(0, 10)
      .replace(/-/g, '');
    const rawSalesDt = String(reqPayload.salesDt || '').trim();
    if (!sandbox && /^\d{8}$/.test(rawSalesDt) && rawSalesDt > eatToday) {
      return jsonResponse(
        400,
        {
          error: `Invoice date (${rawSalesDt}) is in the future. Live KRA eTIMS invoices cannot be post-dated beyond today (${eatToday}).`,
        },
        request,
      );
    }

    const finalPayload = {
      ...reqPayload,
      tin,
      bhfId,
      invcNo,
      salesDt: /^\d{8}$/.test(rawSalesDt) && rawSalesDt <= eatToday ? rawSalesDt : (sandbox && /^\d{8}$/.test(rawSalesDt) ? rawSalesDt : eatToday),
      rcptTyCd: isCreditNote ? 'R' : (reqPayload.rcptTyCd || 'S'),
      salesSttsCd: isCreditNote ? '02' : (reqPayload.salesSttsCd || '02'),
      orgInvcNo: isCreditNote ? Number(body?.originalInvcNo || reqPayload.orgInvcNo || 0) : 0,
      rfdRsnCd: isCreditNote ? (reqPayload.rfdRsnCd || '01') : (reqPayload.rfdRsnCd ?? null),
      rfdDt: isCreditNote ? (reqPayload.rfdDt || reqPayload.cfmDt) : (reqPayload.rfdDt ?? null),
      taxRtE: Number(reqPayload.taxblAmtE || 0) > 0 ? (reqPayload.taxRtE ?? 0) : 0,
      receipt: sanitizedReceipt,
      itemList: normalizedItems,
    };

    if (isCreditNote && (!Number.isInteger(finalPayload.orgInvcNo) || finalPayload.orgInvcNo <= 0)) {
      return jsonResponse(400, { error: 'Credit Note requires originalInvcNo > 0.' }, request);
    }

    const base = sandbox ? SANDBOX_API_BASE : PROD_API_BASE;
    const kraRes = await fetchImpl(`${base}/saveTrnsSalesOsdc`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        tin,
        bhfId,
        cmcKey,
      },
      body: JSON.stringify(finalPayload),
    });

    const kraJson = await kraRes.json();
    if (!kraRes.ok || (kraJson.resultCd && kraJson.resultCd !== '000')) {
      return jsonResponse(
        502,
        {
          error: kraJson.resultMsg || `KRA eTIMS rejected transaction (HTTP ${kraRes.status}).`,
          kraResponse: kraJson,
        },
        request,
      );
    }

    const data = kraJson.data || {};
    const pinnedSdc = (env.KRA_SDC_ID || '').trim().toUpperCase();
    const cuSerial = !sandbox && pinnedSdc
      ? pinnedSdc
      : (body?.cuSerial || pinnedSdc || tin).toString().trim();
    const rcptNo = data.curRcptNo ?? data.rcptNo ?? invcNo;
    const rcptSign = String(data.rcptSign || '');
    const host = sandbox ? 'https://etims-sbx.kra.go.ke' : 'https://etims.kra.go.ke';
    const qrCodeUrl = rcptSign
      ? `${host}/common/link/etims/receipt/indexEtimsInvoiceData?Data=${tin}${bhfId}${rcptSign}`
      : '';
    const cuInvoiceNumber = `${cuSerial}/${rcptNo}`;

    if (trdInvcNo && rcptSign) {
      await recordIdempotentSubmission(env, {
        envKey,
        tin,
        bhfId,
        trdInvcNo,
        rcptTyCd,
        invcNo,
        cuInvoiceNumber,
        rcptSign,
        intrData: String(data.intrData || data.intrlData || ''),
        sdcDateTime: String(data.sdcDateTime || data.vsdcRcptPbctDate || ''),
        qrCodeUrl,
        responseJson: JSON.stringify(data),
      });
    }

    return jsonResponse(
      200,
      {
        ok: true,
        invcNo,
        cuInvoiceNumber,
        qrCodeUrl,
        data,
      },
      request,
    );
  }

  return jsonResponse(404, { error: 'Route not found.' }, request);
}

export default {
  async fetch(request, env, ctx) {
    return handleOscuRequest(request, env, ctx);
  },
};
