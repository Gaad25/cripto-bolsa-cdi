"""Coleta das fontes para a camada bruta do DuckDB.

Cada série é baixada inteira, validada e só então troca a versão anterior, em
uma transação. Rodar duas vezes não duplica nada, e uma falha no meio mantém
os dados da última coleta boa.
"""
import logging
import time
from datetime import date, timedelta

import duckdb
import pandas as pd
import requests

from src import config

log = logging.getLogger("projeto")
URL_SGS = "https://api.bcb.gov.br/dados/serie/bcdata.sgs.{serie}/dados"


class FonteIndisponivel(RuntimeError):
    """A fonte não respondeu ou respondeu algo que não dá para usar."""


def criar_tabelas(con: duckdb.DuckDBPyConnection) -> None:
    con.execute("""
        CREATE TABLE IF NOT EXISTS raw_sgs (
            serie INTEGER, data DATE, valor DOUBLE, coletado_em TIMESTAMP,
            PRIMARY KEY (serie, data));
        CREATE TABLE IF NOT EXISTS raw_yahoo (
            ticker VARCHAR, data DATE, fechamento DOUBLE, coletado_em TIMESTAMP,
            PRIMARY KEY (ticker, data));
        CREATE TABLE IF NOT EXISTS raw_calendario_b3 (data DATE PRIMARY KEY);
        CREATE TABLE IF NOT EXISTS raw_coletas (
            fonte VARCHAR, inicio DATE, fim DATE, linhas INTEGER, coletado_em TIMESTAMP);
    """)


def dividir_periodo(inicio: date, fim: date, anos: int = 5) -> list[tuple[date, date]]:
    """Divide o período em blocos. O SGS recusa consultas diárias acima de 10 anos."""
    blocos = []
    while inicio <= fim:
        limite = (pd.Timestamp(inicio) + pd.DateOffset(years=anos)).date() - timedelta(days=1)
        blocos.append((inicio, min(limite, fim)))
        inicio = limite + timedelta(days=1)
    return blocos


def _tentar(funcao, nome: str, tentativas: int = 4, espera: float = 3):
    for n in range(1, tentativas + 1):
        try:
            return funcao()
        except Exception as erro:  # rede, HTTP, JSON: tudo vira nova tentativa
            log.warning("  %s: tentativa %d de %d falhou (%s: %s)",
                        nome, n, tentativas, type(erro).__name__, str(erro)[:200])
            ultimo = erro
            if n < tentativas:
                time.sleep(espera * 2 ** (n - 1))
    raise FonteIndisponivel(f"{nome} falhou após {tentativas} tentativas: {ultimo}")


def baixar_sgs(serie: int, inicio: date, fim: date) -> pd.DataFrame:
    partes = []
    for ini, ate in dividir_periodo(inicio, fim):
        def consulta(ini=ini, ate=ate):
            r = requests.get(
                URL_SGS.format(serie=serie), timeout=60,
                params={"formato": "json", "dataInicial": f"{ini:%d/%m/%Y}",
                        "dataFinal": f"{ate:%d/%m/%Y}"})
            r.raise_for_status()
            return r.json()
        partes.extend(_tentar(consulta, f"SGS série {serie} ({ini} a {ate})"))
    df = pd.DataFrame(partes, columns=["data", "valor"])
    df["data"] = pd.to_datetime(df["data"], format="%d/%m/%Y").dt.date
    df["valor"] = pd.to_numeric(df["valor"])
    return df


def baixar_yahoo(ticker: str, inicio: date, fim: date) -> pd.DataFrame:
    import yfinance as yf

    def consulta():
        # 'end' é exclusivo no yfinance. auto_adjust=False mantém o fechamento publicado.
        h = yf.Ticker(ticker).history(start=str(inicio), end=str(fim + timedelta(days=1)),
                                      interval="1d", auto_adjust=False)
        if h.empty:
            raise ValueError("resposta vazia")
        return h
    h = _tentar(consulta, f"Yahoo {ticker}")
    return pd.DataFrame({"data": [d.date() for d in h.index], "valor": h["Close"].to_numpy()})


def validar(df: pd.DataFrame, nome: str, inicio: date, fim: date) -> None:
    """Barra respostas claramente erradas antes de trocar os dados bons."""
    if df.empty:
        raise FonteIndisponivel(f"{nome}: nenhuma linha")
    if df["data"].duplicated().any():
        raise FonteIndisponivel(f"{nome}: datas repetidas na resposta")
    folga = timedelta(days=10)
    if df["data"].min() > inicio + folga or df["data"].max() < fim - folga:
        raise FonteIndisponivel(
            f"{nome}: período incompleto ({df['data'].min()} a {df['data'].max()})")


def validar_unidade_cdi(df: pd.DataFrame) -> None:
    """A série 12 vem em % ao dia. Anualizada, precisa cair em uma faixa plausível."""
    anual = (1 + df["valor"] / 100) ** 252 - 1
    if not anual.between(0.015, 0.30).all():
        raise FonteIndisponivel("SGS 12: valores não parecem CDI em % ao dia")


def gravar(con, tabela: str, chave_coluna: str, chave, df: pd.DataFrame,
           inicio: date, fim: date) -> None:
    valor = "valor" if tabela == "raw_sgs" else "fechamento"
    novo = df[["data", "valor"]]
    con.register("novo", novo)
    con.execute("BEGIN")
    try:
        con.execute(f"DELETE FROM {tabela} WHERE {chave_coluna} = ?", [chave])
        con.execute(f"""INSERT INTO {tabela} ({chave_coluna}, data, {valor}, coletado_em)
                        SELECT ?, data, valor, now()::TIMESTAMP FROM novo""", [chave])
        con.execute("INSERT INTO raw_coletas VALUES (?, ?, ?, ?, now()::TIMESTAMP)",
                    [str(chave), inicio, fim, len(df)])
        con.execute("COMMIT")
    except Exception:
        con.execute("ROLLBACK")
        raise
    finally:
        con.unregister("novo")


def gravar_calendario(con, inicio: date, fim: date) -> int:
    """Pregões da B3 por uma fonte independente do Yahoo."""
    import exchange_calendars as xcals
    sessoes = xcals.get_calendar("BVMF", start=str(inicio), end=str(fim)).sessions
    con.execute("DELETE FROM raw_calendario_b3")
    con.executemany("INSERT INTO raw_calendario_b3 VALUES (?)", [[d.date()] for d in sessoes])
    return len(sessoes)


def coletar(con, inicio: date, fim: date) -> None:
    """Baixa tudo primeiro e só grava se as cinco séries estiverem boas."""
    criar_tabelas(con)
    baixados, falhas = [], []
    for serie, nome in config.SERIES_SGS.items():
        baixados.append(("raw_sgs", "serie", serie, f"SGS {serie} - {nome}",
                         lambda s=serie: baixar_sgs(s, inicio, fim)))
    for ticker, nome in config.TICKERS.items():
        baixados.append(("raw_yahoo", "ticker", ticker, f"Yahoo {ticker} - {nome}",
                         lambda t=ticker: baixar_yahoo(t, inicio, fim)))
    prontos = []
    for tabela, coluna, chave, nome, baixar in baixados:
        try:
            df = baixar()
            validar(df, nome, inicio, fim)
            if chave == 12:
                validar_unidade_cdi(df)
            prontos.append((tabela, coluna, chave, df))
            log.info("  OK     %s: %d linhas, %s a %s", nome, len(df),
                     df["data"].min(), df["data"].max())
        except FonteIndisponivel as erro:
            falhas.append(nome)
            log.error("  FALHOU %s: %s", nome, erro)
    if falhas:
        raise FonteIndisponivel("Nada foi gravado. Fontes com problema: " + "; ".join(falhas))
    for tabela, coluna, chave, df in prontos:
        gravar(con, tabela, coluna, chave, df, inicio, fim)
    log.info("  OK     Calendário B3: %d pregões", gravar_calendario(con, inicio, fim))
