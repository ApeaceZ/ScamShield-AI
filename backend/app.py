from fastapi import FastAPI, UploadFile, File, HTTPException, Form, Header, Request
from fastapi.middleware.cors import CORSMiddleware
from openai import OpenAI
import os
import uuid
import time
import re
import random
import httpx
from datetime import datetime, timedelta
from typing import Dict, List, Optional
from pymongo import MongoClient
from jose import jwt, JWTError
from passlib.context import CryptContext

app = FastAPI(title="ScamShield AI Backend - Production Flow")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# ===================== MONGODB =====================
MONGO_URI = os.getenv("MONGO_URI", "mongodb+srv://nafisplayz_db_user:DdiPLrW35pTciDt9@cluster0.kdw1b4j.mongodb.net/")
MONGO_DB = os.getenv("MONGO_DB", "scamshield")
mongo_client = MongoClient(MONGO_URI)
db = mongo_client[MONGO_DB]
users_col = db["users"]
otps_col = db["otps"]

# ===================== JWT =====================
JWT_SECRET = os.getenv("JWT_SECRET", "scamshield-jwt-secret-fyp-2025")
JWT_ALGORITHM = "HS256"
JWT_EXPIRY_HOURS = 24

pwd_context = CryptContext(schemes=["bcrypt"], deprecated="auto")

def create_jwt(phone_number: str) -> str:
    payload = {
        "sub": phone_number,
        "phone": phone_number,
        "exp": datetime.utcnow() + timedelta(hours=JWT_EXPIRY_HOURS),
        "iat": datetime.utcnow(),
    }
    return jwt.encode(payload, JWT_SECRET, algorithm=JWT_ALGORITHM)

def verify_jwt(token: str) -> Optional[str]:
    try:
        payload = jwt.decode(token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
        return payload.get("phone")
    except JWTError:
        return None

# ===================== WASENDER API =====================
WASENDER_API_KEY = os.getenv("WASENDER_API_KEY", "bb66e9b6f50dd7d3291b2769b4504fc0506257725f2262a59754dc9531dd4cd1")
WASENDER_URL = "https://www.wasenderapi.com/api/send-message"

async def send_whatsapp_otp(phone: str, otp: str) -> dict:
    """Send OTP via WaSender API. Returns result dict."""
    try:
        # Ensure phone is in international format without +
        clean_phone = phone.replace("+", "").replace(" ", "").strip()
        message = f"Your ScamShield AI verification code is: {otp}\n\nThis code expires in 5 minutes. Do not share it with anyone."
        
        async with httpx.AsyncClient(timeout=15.0) as client:
            resp = await client.post(
                WASENDER_URL,
                headers={
                    "Authorization": f"Bearer {WASENDER_API_KEY}",
                    "Content-Type": "application/json",
                },
                json={
                    "to": clean_phone,
                    "text": message,
                },
            )
            result = resp.json()
            if resp.status_code == 200:
                return {"success": True, "message": "OTP sent successfully"}
            elif resp.status_code == 429:
                retry = result.get("retry_after", 60)
                return {"success": False, "rate_limited": True, "retry_after": retry, "message": result.get("message", "Rate limited")}
            else:
                return {"success": False, "message": result.get("message", "Unknown error")}
    except Exception as e:
        print(f"WaSender error: {e}")
        return {"success": False, "message": str(e)}

def generate_otp(length: int = 6) -> str:
    return "".join(random.choices("0123456789", k=length))

# ===================== AUTH ROUTES =====================

@app.post("/auth/send-otp")
async def send_otp(payload: dict):
    """Send OTP to phone number via WhatsApp."""
    phone = payload.get("phone_number", "").strip()
    if not phone:
        raise HTTPException(status_code=400, detail="Phone number is required")
    
    # Basic phone validation
    clean = phone.replace("+", "").replace(" ", "")
    if not clean.isdigit() or len(clean) < 8:
        raise HTTPException(status_code=400, detail="Invalid phone number format")

    # Rate limiting: allow resend after 30 seconds
    existing = otps_col.find_one({"phone": phone})
    if existing:
        elapsed = time.time() - existing.get("created_at", 0)
        if elapsed < 30:
            remaining = int(30 - elapsed)
            raise HTTPException(
                status_code=429,
                detail=f"Please wait {remaining} seconds before requesting a new OTP"
            )

    # Generate and store OTP
    otp = generate_otp()
    otps_col.update_one(
        {"phone": phone},
        {"$set": {
            "phone": phone,
            "otp": otp,
            "created_at": time.time(),
            "expires_at": time.time() + 300,  # 5 minutes
            "verified": False,
        }},
        upsert=True,
    )

    # Send via WaSender
    result = await send_whatsapp_otp(phone, otp)
    
    if result.get("rate_limited"):
        # Rate limited - return OTP for dev but tell user to wait
        print(f"[DEV MODE - RATE LIMITED] OTP for {phone}: {otp}")
        return {
            "message": result.get("message", "Rate limited"),
            "phone": phone,
            "otp": otp,
            "retry_after": result.get("retry_after", 60),
            "developer_note": f"WaSender free trial: 1 msg/min. Wait {result.get('retry_after', 60)}s. OTP provided for testing."
        }
    
    if not result.get("success"):
        # Failed to send via WaSender - return OTP for dev
        print(f"[DEV MODE] OTP for {phone}: {otp}")
        return {
            "message": "OTP sent via WhatsApp",
            "phone": phone,
            "otp": otp,
            "developer_note": "WaSender might not be configured. Using OTP from response for testing."
        }

    return {"message": "OTP sent successfully", "phone": phone}


@app.post("/auth/verify-otp")
async def verify_otp(payload: dict):
    """Verify OTP and return JWT token."""
    phone = payload.get("phone_number", "").strip()
    otp = payload.get("otp", "").strip()

    if not phone or not otp:
        raise HTTPException(status_code=400, detail="Phone number and OTP are required")

    # Find OTP record
    record = otps_col.find_one({"phone": phone})
    if not record:
        raise HTTPException(status_code=400, detail="No OTP was sent to this number")

    if record.get("verified"):
        raise HTTPException(status_code=400, detail="OTP already verified")

    if time.time() > record.get("expires_at", 0):
        otps_col.delete_one({"phone": phone})
        raise HTTPException(status_code=400, detail="OTP has expired. Please request a new one")

    if record.get("otp") != otp:
        raise HTTPException(status_code=400, detail="Invalid OTP")

    # Mark OTP as verified
    otps_col.update_one({"phone": phone}, {"$set": {"verified": True}})

    # Create or update user in MongoDB
    user = users_col.find_one({"phone": phone})
    is_new = False
    if not user:
        users_col.insert_one({
            "phone": phone,
            "created_at": datetime.utcnow(),
            "last_login": datetime.utcnow(),
            "report_count": 0,
        })
        is_new = True
    else:
        users_col.update_one({"phone": phone}, {"$set": {"last_login": datetime.utcnow()}})

    # Generate JWT
    token = create_jwt(phone)

    return {
        "message": "Verified successfully",
        "token": token,
        "phone": phone,
        "is_new_user": is_new,
    }


@app.post("/auth/refresh")
async def refresh_token(authorization: Optional[str] = Header(None)):
    """Refresh JWT token."""
    if not authorization:
        raise HTTPException(status_code=401, detail="No authorization header")
    
    token = authorization.replace("Bearer ", "")
    phone = verify_jwt(token)
    if not phone:
        raise HTTPException(status_code=401, detail="Invalid or expired token")

    new_token = create_jwt(phone)
    return {"token": new_token, "phone": phone}


# ===================== SECURITY =====================
API_KEY = os.getenv("SCAMSHIELD_API_KEY", "my-fyp-key")

DEVICE_DB: Dict[str, dict] = {}

def verify_api_key(x_api_key: Optional[str]):
    # Allow JWT auth as alternative to API key
    if x_api_key and x_api_key.startswith("ey"):
        phone = verify_jwt(x_api_key)
        if phone:
            return {"type": "user", "phone": phone}
    if x_api_key != API_KEY:
        raise HTTPException(status_code=401, detail="Unauthorized")
    return {"type": "api_key"}

def get_device(device_id: str):
    if not device_id or device_id == "unknown":
        device_id = "unknown-device"
    if device_id not in DEVICE_DB:
        DEVICE_DB[device_id] = {
            "request_count": 0,
            "high_risk_count": 0,
            "blocked": False,
            "last_seen": time.time(),
        }
    return DEVICE_DB[device_id]

def track_device(device_id: str):
    device = get_device(device_id)
    if device["blocked"]:
        raise HTTPException(status_code=403, detail="Device blocked due to suspicious usage")
    device["request_count"] += 1
    device["last_seen"] = time.time()
    if device["request_count"] > 300:
        raise HTTPException(status_code=429, detail="Too many requests from this device")
    return device

api_key = os.getenv("OPENAI_API_KEY")
if not api_key:
    raise ValueError("OPENAI_API_KEY is not set. Please set it in environment.")

client = OpenAI(api_key=api_key)

NUMBER_DB = {
    "+60123456789": {"status": "SCAM", "category": "Bank Impersonation", "report_count": 5, "reputation_score": 0.95},
    "+60111111111": {"status": "SPAM", "category": "Telemarketing", "report_count": 3, "reputation_score": 0.70},
    "+60187654321": {"status": "SAFE", "category": "Verified Personal", "report_count": 0, "reputation_score": 0.05},
}

HEATMAP_DB: Dict[str, dict] = {}
SESSION_DB: Dict[str, dict] = {}

RISK_RANK = {"LOW": 1, "CAUTION": 2, "SUSPICIOUS": 3, "HIGH": 4}

HIGH_RISK_PATTERNS = [
    ["otp"], ["tac"], ["one time password"], ["security code"], ["verification code"], ["sms code"],
    ["kod", "otp"], ["kod", "tac"], ["kod", "pengesahan"], ["nombor", "otp"],
    ["bagi", "otp"], ["bagi", "kod"], ["beri", "otp"], ["beri", "kod"],
    ["kongsi", "otp"], ["kongsi", "kod"], ["hantar", "otp"], ["hantar", "kod"],
    ["share", "otp"], ["give", "otp"], ["send", "otp"], ["tell", "otp"],
]

IMPERSONATION_WORDS = [
    "bank", "maybank", "cimb", "public bank", "rhb", "hong leong", "touch n go", "tng",
    "lhdn", "police", "polis", "court", "mahkamah", "customs", "kastam", "akaun", "account",
]

URGENCY_WORDS = ["urgent", "immediately", "right now", "now", "cepat", "segera", "sekarang", "hari ini", "last warning", "final warning"]
SENSITIVE_WORDS = ["otp", "tac", "pin", "password", "kata laluan", "kod", "security code", "verification code"]
ACTION_WORDS = ["verify", "confirm", "transfer", "pay", "bayar", "sahkan", "pengesahan", "aktifkan", "reactivate", "unblock", "release"]

HIGH_RISK = {"otp": 8, "one time password": 8, "tac": 8, "pin": 6, "security code": 7, "verification code": 7, "password": 6, "kata laluan": 6}
MEDIUM_RISK = {"bank": 3, "account": 3, "akaun": 3, "verify": 3, "sahkan": 3, "pengesahan": 3, "suspended": 4, "blocked": 4, "dibekukan": 4, "disekat": 4, "transfer": 3, "payment": 3, "bayaran": 3}
LOW_RISK = {"urgent": 2, "immediately": 2, "important": 1, "cepat": 2, "segera": 2, "sekarang": 2}

PHRASE_RULES = [
    {"name": "OTP request", "patterns": ["otp"], "score": 10},
    {"name": "TAC request", "patterns": ["tac"], "score": 10},
    {"name": "Bank verification", "patterns": ["bank", "verify"], "score": 5},
    {"name": "Account suspension", "patterns": ["account", "suspended"], "score": 6},
    {"name": "Akaun disekat", "patterns": ["akaun", "disekat"], "score": 6},
    {"name": "Kod pengesahan", "patterns": ["kod", "pengesahan"], "score": 8},
    {"name": "Urgency pressure", "patterns": ["urgent"], "score": 3},
    {"name": "Malay urgency pressure", "patterns": ["segera"], "score": 3},
]

def normalize(text: str) -> str:
    text = text.lower()
    text = re.sub(r"[^a-z0-9\s+]", " ", text)
    return " ".join(text.split())

def contains_pattern(text: str, pattern: List[str]) -> bool:
    return all(p in text for p in pattern)

def detect_high_risk(text: str) -> bool:
    return any(contains_pattern(text, p) for p in HIGH_RISK_PATTERNS)

def detect_impersonation(text: str) -> bool:
    return any(w in text for w in IMPERSONATION_WORDS)

def detect_urgency(text: str) -> bool:
    return any(w in text for w in URGENCY_WORDS)

def detect_sensitive_request(text: str) -> bool:
    return any(w in text for w in SENSITIVE_WORDS) and any(w in text for w in ACTION_WORDS)

def score_keywords(text: str):
    score, hits = 0, []
    for group in (HIGH_RISK, MEDIUM_RISK, LOW_RISK):
        for k, v in group.items():
            if k in text:
                score += v
                hits.append(k)
    return score, hits

def score_phrases(text: str):
    score, rules = 0, []
    for rule in PHRASE_RULES:
        if all(p in text for p in rule["patterns"]):
            score += rule["score"]
            rules.append(rule["name"])
    return score, rules

def calculate_probability(score: int, hits: list, rules: list, text: str) -> float:
    prob = 0.05 + min(score * 0.06, 0.65) + min(len(hits) * 0.04, 0.20) + min(len(rules) * 0.08, 0.20)
    if len(text.split()) < 3:
        prob -= 0.08
    return round(max(0.01, min(prob, 0.99)), 2)

def get_risk(prob: float) -> str:
    if prob >= 0.80: return "HIGH"
    if prob >= 0.55: return "SUSPICIOUS"
    if prob >= 0.30: return "CAUTION"
    return "LOW"

def max_risk(a: str, b: str) -> str:
    return a if RISK_RANK.get(a, 0) >= RISK_RANK.get(b, 0) else b

def build_recommendations(risk: str):
    if risk == "HIGH":
        return ["Do NOT share OTP, TAC, PIN, password, or banking details.", "End the call if the caller pressures you.", "Contact the official organization using a verified number.", "Block or report this number if you do not recognize it."]
    if risk == "SUSPICIOUS":
        return ["Do not share personal or banking details.", "Ask the caller to verify through official channels.", "Be careful with urgency or pressure."]
    if risk == "CAUTION":
        return ["Stay alert.", "Avoid sharing sensitive information."]
    return ["Call appears safe based on current speech.", "Continue monitoring."]

def build_reason(risk: str):
    if risk == "HIGH": return "Strong scam signals detected. The caller may be requesting sensitive information or applying pressure."
    if risk == "SUSPICIOUS": return "Multiple suspicious phrases detected. Verify the caller before continuing."
    if risk == "CAUTION": return "Some risky language detected. Stay alert and avoid sharing sensitive information."
    return "No strong scam indicators detected in this chunk."

def get_number_data(number: Optional[str]):
    if not number or number == "unknown":
        return {"status": "UNKNOWN", "category": "No Number Provided", "report_count": 0, "reputation_score": 0.0}
    return NUMBER_DB.get(number, {"status": "UNKNOWN", "category": "Unknown Number", "report_count": 0, "reputation_score": 0.0})

def combine_result(voice_risk: str, number_data: dict) -> str:
    status = number_data.get("status", "UNKNOWN")
    if status == "SCAM" or voice_risk == "HIGH": return "HIGH RISK CALL"
    if voice_risk == "SUSPICIOUS" and status in ["SCAM", "SPAM"]: return "HIGH RISK CALL"
    if status == "SPAM": return "SPAM CALL"
    if voice_risk == "SUSPICIOUS": return "SUSPICIOUS CALL"
    if voice_risk == "CAUTION": return "CAUTION CALL"
    return "SAFE CALL"

def update_reputation(number: str):
    data = NUMBER_DB[number]
    reports = data.get("report_count", 0)
    if reports >= 5: data["status"] = "SCAM"
    elif reports >= 3: data["status"] = "SPAM"
    data["reputation_score"] = round(min(reports / 5, 1.0), 2)

def update_heatmap(phone_number: Optional[str], risk: str):
    prefix = phone_number[:5] if phone_number and len(phone_number) >= 5 else "unknown"
    HEATMAP_DB.setdefault(prefix, {"total": 0, "high": 0, "suspicious": 0, "caution": 0, "safe": 0})
    HEATMAP_DB[prefix]["total"] += 1
    if risk == "HIGH": HEATMAP_DB[prefix]["high"] += 1
    elif risk == "SUSPICIOUS": HEATMAP_DB[prefix]["suspicious"] += 1
    elif risk == "CAUTION": HEATMAP_DB[prefix]["caution"] += 1
    else: HEATMAP_DB[prefix]["safe"] += 1

def get_session(session_id: str, phone_number: str):
    SESSION_DB.setdefault(session_id, {"phone_number": phone_number, "started_at": time.time(), "highest_risk": "LOW", "highest_probability": 0.01, "total_score": 0, "transcript": "", "hits": [], "block_prompted": False})
    return SESSION_DB[session_id]

def analyze_text(text: str):
    text = normalize(text)
    k_score, k_hits = score_keywords(text)
    p_score, p_rules = score_phrases(text)
    total = k_score + p_score
    hits = list(dict.fromkeys(k_hits + p_rules))
    urgency = detect_urgency(text)
    if detect_high_risk(text):
        return {"chunk_score": max(total, 12), "risk_level": "HIGH", "scam_probability": 0.95, "hits": list(dict.fromkeys(hits + ["Sensitive OTP/TAC/code request"])), "reason": "Sensitive OTP/TAC/code request detected.", "recommendations": build_recommendations("HIGH"), "ai_breakdown": {"keyword": 1.0, "pattern": 1.0, "urgency": 0.8 if urgency else 0.4, "overall": 0.95}}
    if detect_sensitive_request(text):
        return {"chunk_score": max(total, 10), "risk_level": "HIGH", "scam_probability": 0.90, "hits": list(dict.fromkeys(hits + ["Sensitive information request"])), "reason": "Sensitive information request detected.", "recommendations": build_recommendations("HIGH"), "ai_breakdown": {"keyword": 0.9, "pattern": 0.9, "urgency": 0.7 if urgency else 0.4, "overall": 0.90}}
    if detect_impersonation(text) and urgency:
        return {"chunk_score": max(total, 9), "risk_level": "HIGH", "scam_probability": 0.85, "hits": list(dict.fromkeys(hits + ["Organization impersonation", "Urgency pressure"])), "reason": "Caller appears to impersonate an organization while applying urgency pressure.", "recommendations": build_recommendations("HIGH"), "ai_breakdown": {"keyword": 0.75, "pattern": 0.8, "urgency": 0.9, "overall": 0.85}}
    if detect_impersonation(text):
        total += 3
        hits.append("Possible organization impersonation")
    prob = calculate_probability(total, k_hits, p_rules, text)
    risk = get_risk(prob)
    return {"chunk_score": total, "risk_level": risk, "scam_probability": prob, "hits": list(dict.fromkeys(hits)), "reason": build_reason(risk), "recommendations": build_recommendations(risk), "ai_breakdown": {"keyword": round(min(k_score / 15, 1), 2), "pattern": round(min(p_score / 15, 1), 2), "urgency": 0.8 if urgency else 0.2, "overall": prob}}

def empty_audio_response(phone_number: str, session_id: str):
    number_data = get_number_data(phone_number)
    session = get_session(session_id, phone_number)
    final_decision = combine_result(session["highest_risk"], number_data)
    return {"speech_detected": False, "recognized_text": "", "chunk_score": 0, "chunk_risk": "LOW", "session_risk": session["highest_risk"], "risk_level": session["highest_risk"], "total_score": session["total_score"], "scam_probability": session["highest_probability"], "hits": session["hits"], "reason": "No clear speech detected. Keeping previous session risk.", "recommendations": build_recommendations(session["highest_risk"]), "ai_breakdown": {"keyword": 0, "pattern": 0, "urgency": 0, "overall": session["highest_probability"]}, "number_status": number_data["status"], "number_category": number_data["category"], "report_count": number_data["report_count"], "reputation_score": number_data["reputation_score"], "final_decision": final_decision, "block_recommended": session["highest_risk"] == "HIGH" or number_data["status"] == "SCAM", "ask_user_to_block": False, "session_id": session_id}

@app.get("/")
def root():
    return {"status": "ScamShield running", "mode": "production-flow"}

@app.post("/start-session")
def start_session(payload: dict):
    phone_number = payload.get("phone_number", "unknown")
    session_id = str(uuid.uuid4())
    get_session(session_id, phone_number)
    return {"session_id": session_id, "phone_number": phone_number, "number_data": get_number_data(phone_number)}

@app.post("/end-session")
def end_session(payload: dict):
    session_id = payload.get("session_id")
    if session_id and session_id in SESSION_DB:
        session = SESSION_DB.pop(session_id)
        return {"message": "Session ended", "session": session}
    return {"message": "No active session found"}

@app.post("/check-number")
def check_number(payload: dict):
    return get_number_data(payload.get("phone_number"))

@app.post("/report-number")
def report_number(payload: dict):
    number = payload.get("phone_number")
    category = payload.get("category", "SCAM")
    if not number: raise HTTPException(status_code=400, detail="phone_number is required")
    if number not in NUMBER_DB:
        NUMBER_DB[number] = {"status": category, "category": category, "report_count": 1, "reputation_score": 0.2}
    else:
        NUMBER_DB[number]["report_count"] += 1
        NUMBER_DB[number]["category"] = category
    update_reputation(number)
    return {"message": "Number reported successfully", "data": NUMBER_DB[number]}

@app.get("/heatmap")
def heatmap():
    return HEATMAP_DB

@app.post("/analyze")
async def analyze_audio(
    request: Request,
    file: UploadFile = File(...),
    phone_number: str = Form("unknown"),
    session_id: str = Form("default"),
    device_id: str = Form("unknown"),
    x_api_key: Optional[str] = Header(None),
):
    temp_path = f"temp_{uuid.uuid4()}.wav"
    try:
        verify_api_key(x_api_key)
        device = track_device(device_id)
        phone_number = phone_number or "unknown"
        session_id = session_id or "default"
        session = get_session(session_id, phone_number)
        with open(temp_path, "wb") as f:
            f.write(await file.read())
        file_size = os.path.getsize(temp_path)
        if file_size > 2 * 1024 * 1024:
            raise HTTPException(status_code=400, detail="File too large. Maximum size is 2MB.")
        content_type = file.content_type or ""
        allowed_content_types = ["audio/wav", "audio/x-wav", "audio/mpeg", "audio/mp4", "audio/webm", "application/octet-stream"]
        if content_type and content_type not in allowed_content_types and not content_type.startswith("audio/"):
            raise HTTPException(status_code=400, detail="Invalid file type. Audio file required.")
        if file_size < 5000:
            return empty_audio_response(phone_number, session_id)
        with open(temp_path, "rb") as audio_file:
            transcript = client.audio.transcriptions.create(model="gpt-4o-mini-transcribe", file=audio_file)
        text = transcript.text.strip()[:300]
        if not text:
            return empty_audio_response(phone_number, session_id)
        voice_result = analyze_text(text)
        number_data = get_number_data(phone_number)
        chunk_risk = voice_result["risk_level"]
        session["highest_risk"] = max_risk(session["highest_risk"], chunk_risk)
        session["highest_probability"] = max(session["highest_probability"], voice_result["scam_probability"])
        session["total_score"] += voice_result["chunk_score"]
        if text and text not in session["transcript"]:
            session["transcript"] = f"{session['transcript']}\n{text}".strip()
        session["hits"] = list(dict.fromkeys(session["hits"] + voice_result["hits"]))
        final_decision = combine_result(session["highest_risk"], number_data)
        update_heatmap(phone_number, session["highest_risk"])
        block_recommended = session["highest_risk"] == "HIGH" or number_data["status"] == "SCAM"
        ask_user_to_block = block_recommended and not session["block_prompted"]
        if ask_user_to_block:
            session["block_prompted"] = True
        if session["highest_risk"] == "HIGH":
            device["high_risk_count"] += 1
            if device["high_risk_count"] > 20:
                device["blocked"] = True
        return {"speech_detected": True, "recognized_text": text, "chunk_score": voice_result["chunk_score"], "chunk_risk": chunk_risk, "session_risk": session["highest_risk"], "risk_level": session["highest_risk"], "total_score": session["total_score"], "scam_probability": session["highest_probability"], "hits": session["hits"], "reason": voice_result["reason"], "recommendations": build_recommendations(session["highest_risk"]), "ai_breakdown": {**voice_result["ai_breakdown"], "overall": session["highest_probability"]}, "number_status": number_data["status"], "number_category": number_data["category"], "report_count": number_data["report_count"], "reputation_score": number_data["reputation_score"], "final_decision": final_decision, "block_recommended": block_recommended, "ask_user_to_block": ask_user_to_block, "session_id": session_id, "device_id": device_id}
    except Exception as e:
        print("BACKEND ERROR:", str(e))
        raise HTTPException(status_code=500, detail=str(e))
    finally:
        if os.path.exists(temp_path):
            os.remove(temp_path)