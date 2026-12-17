"""Coleta sem rede: divisão de período, repetição e proteção contra resposta ruim."""
from datetime import date

import duckdb
import pandas as pd
import pytest

from src import coleta, config


def respostas(monkeypatch, quebrar=None):
    dias = [d.date() for d in pd.bdate_range("2018-01-01", "2018-01-31")]

    def falso(chave, *_):
        if chave == quebrar:
            raise coleta.FonteIndisponivel("fora do ar")
        return pd.DataFrame({"data": dias, "valor": [0.026 if chave == 12 else 100.0] * len(dias)})
    monkeypatch.setattr(coleta, "baixar_sgs", falso)
    monkeypatch.setattr(coleta, "baixar_yahoo", falso)
    return len(dias)


def test_rodar_duas_vezes_nao_duplica(monkeypatch):
    n = respostas(monkeypatch)
    con = duckdb.connect()
    for _ in range(2):
        coleta.coletar(con, date(2018, 1, 1), date(2018, 1, 31))
    assert con.execute("SELECT count(*) FROM raw_sgs").fetchone()[0] == 2 * n
    assert con.execute("SELECT count(*) FROM raw_yahoo").fetchone()[0] == 3 * n


def test_fonte_fora_do_ar_mantem_dados_anteriores(monkeypatch):
    n = respostas(monkeypatch)
    con = duckdb.connect()
    coleta.coletar(con, date(2018, 1, 1), date(2018, 1, 31))
    respostas(monkeypatch, quebrar="BTC-USD")
    with pytest.raises(coleta.FonteIndisponivel, match="Bitcoin"):
        coleta.coletar(con, date(2018, 1, 1), date(2018, 1, 31))
    assert con.execute("SELECT count(*) FROM raw_yahoo").fetchone()[0] == 3 * n


def test_blocos_cobrem_o_periodo_sem_buraco():
    b = coleta.dividir_periodo(date(2017, 12, 1), date(2026, 11, 30))
    assert b == [(date(2017, 12, 1), date(2022, 11, 30)), (date(2022, 12, 1), date(2026, 11, 30))]


def test_cdi_em_unidade_errada_e_recusado():
    with pytest.raises(coleta.FonteIndisponivel):
        coleta.validar_unidade_cdi(pd.DataFrame({"valor": [6.89]}))   # % ao ano, não ao dia


def test_ultimo_mes_completo():
    assert config.ultimo_mes_completo(date(2026, 12, 17)) == date(2026, 11, 30)
