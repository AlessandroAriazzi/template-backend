import os

import firebase_admin
from firebase_admin import credentials

from src.config.settings import settings


def initialize_firebase() -> None:
    if firebase_admin._apps:
        return

    # Locale: file JSON service account Firebase dev
    # Cloud Run: ADC automatiche
    use_adc = (
        settings.FIREBASE_CREDENTIALS_JSON is None
        or not os.path.exists(settings.FIREBASE_CREDENTIALS_JSON)
    )

    if use_adc:
        firebase_admin.initialize_app()
    else:
        cred = credentials.Certificate(settings.FIREBASE_CREDENTIALS_JSON)
        firebase_admin.initialize_app(cred)