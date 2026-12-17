"""Testa o SQL de verdade com séries inventadas e contas feitas à mão.

Todos os números daqui são fictícios e vivem só na memória do teste.
"""
from datetime import date, timedelta
from math import sqrt

import duckdb
import pytest

from src import coleta, modelagem


def montar(dias, ibov=None, btc=None, eth=None, ptax=None, cdi=None, pregoes=None, fim=None):
    """Banco em memória. O primeiro dia é a data-base; o segundo, o início."""
    n = len(dias)
    con = duckdb.connect()
    coleta.criar_tabelas(con)
    for ticker, precos in [("^BVSP", ibov), ("BTC-USD", btc), ("ETH-USD", eth)]:
        for d, v in zip(dias, precos or [100.0] * n):
            if v is not None:
                con.execute("INSERT INTO raw_yahoo VALUES (?, ?, ?, now()::TIMESTAMP)", [ticker, d, v])
    for d, v in zip(dias, ptax or [5.0] * n):
        if v is not None:
            con.execute("INSERT INTO raw_sgs VALUES (1, ?, ?, now()::TIMESTAMP)", [d, v])
    for d, v in (cdi or {d: 0.0 for d in dias}).items():
        con.execute("INSERT INTO raw_sgs VALUES (12, ?, ?, now()::TIMESTAMP)", [d, v])
    for d in pregoes or dias:
        con.execute("INSERT INTO raw_calendario_b3 VALUES (?)", [d])
    modelagem.modelar(con, dias[1], fim or dias[-1])
    return con


def seguidos(n, inicio=date(2018, 1, 1)):
    return [inicio + timedelta(days=i) for i in range(n)]


def valor(con, sql):
    return con.execute(sql).fetchone()[0]


def test_drawdown_topo_fundo_e_recuperacao():
    # 100 → 120 (topo) → 90 (fundo) → 110 → 130 (recuperou). Queda: 90/120 - 1 = -25%.
    d = seguidos(5)
    con = montar(d, ibov=[100, 120, 90, 110, 130])
    linha = con.execute("""SELECT drawdown_max, data_topo, data_fundo, data_recuperacao,
                           dias_queda, dias_recuperacao FROM an_drawdown WHERE serie = 'Ibovespa'""").fetchone()
    assert linha[0] == pytest.approx(-0.25)
    assert linha[1:] == (d[1], d[2], d[4], 1, 2)


def test_drawdown_sem_recuperacao():
    con = montar(seguidos(4), ibov=[100, 200, 100, 150])
    assert con.execute("""SELECT drawdown_max, data_recuperacao, situacao FROM an_drawdown
        WHERE serie = 'Ibovespa'""").fetchone() == (-0.5, None, "Não recuperou até a data final")


def test_cdi_composto():
    # 1% ao dia por 2 dias: 1,01 x 1,01 - 1 = 2,01% (e não 2%). A taxa do último dia
    # ainda não rendeu quando o pregão dele fecha.
    d = seguidos(3)
    con = montar(d, cdi={x: 1.0 for x in d})
    assert valor(con, "SELECT retorno_acumulado FROM an_resumo WHERE serie = 'CDI'") == pytest.approx(0.0201)


def test_cdi_nao_perde_dia_em_que_a_b3_fechou():
    # 4 dias com CDI, mas a B3 fechou no segundo. São 3 taxas: 1,01³ - 1 = 3,0301%.
    d = seguidos(4)
    con = montar(d, cdi={x: 1.0 for x in d}, pregoes=[d[0], d[2], d[3]])
    assert valor(con, "SELECT count(*) FROM base_diaria") == 3
    assert valor(con, "SELECT retorno_acumulado FROM an_resumo WHERE serie = 'CDI'") == pytest.approx(0.030301)


def test_volatilidade_anualizada():
    # Retornos +10%, -10%, +10%, -10%: média 0, soma dos quadrados 0,04, amostra de 4.
    # Desvio = raiz(0,04 / 3) = 11,547%. Ao ano: x raiz(252) = 183,30%.
    con = montar(seguidos(5), ibov=[100, 110, 99, 108.9, 98.01])
    vol = valor(con, "SELECT vol_anualizada FROM an_resumo WHERE serie = 'Ibovespa'")
    assert vol == pytest.approx(sqrt(0.04 / 3) * sqrt(252))
    assert vol == pytest.approx(1.8330, abs=1e-4)


def test_volatilidade_movel_so_com_60_retornos():
    precos = [100.0]
    for i in range(61):
        precos.append(precos[-1] * (1.01 if i % 2 == 0 else 0.99))
    con = montar(seguidos(62), ibov=precos)
    vols = [x[0] for x in con.execute(
        "SELECT vol_60d FROM fato_diario WHERE serie = 'Ibovespa' ORDER BY data").fetchall()]
    assert vols[:60] == [None] * 60          # data-base + 59 retornos
    assert vols[60] == pytest.approx(0.01 * sqrt(60 / 59) * sqrt(252))


def test_sharpe_usa_excesso_sobre_o_cdi():
    # Ativo +3% e +1%, CDI 1% ao dia: excessos 2% e 0%, média 1%, desvio raiz(0,0002).
    d = seguidos(3)
    con = montar(d, ibov=[100, 103, 104.03], cdi={x: 1.0 for x in d})
    assert valor(con, "SELECT sharpe FROM an_resumo WHERE serie = 'Ibovespa'") == pytest.approx(
        0.01 / sqrt(0.0002) * sqrt(252))
    assert valor(con, "SELECT sharpe FROM an_resumo WHERE serie = '100% CDI'") is None


def test_cambio_multiplica():
    # BTC +50% em dólar e dólar +20%: 1,5 x 1,2 - 1 = +80% em reais.
    con = montar(seguidos(2), btc=[100, 150], ptax=[5.0, 6.0])
    usd, fx, brl = con.execute("""SELECT retorno_usd, variacao_dolar, retorno_brl
                                  FROM an_cambio WHERE serie = 'Bitcoin'""").fetchone()
    assert (usd, fx, brl) == pytest.approx((0.5, 0.2, 0.8))


def test_carteira_rebalanceia_no_fim_do_mes():
    # CDI zero. BTC dobra em janeiro e dobra de novo em fevereiro.
    # Com rebalanceamento, 90/10 rende 10% em cada mês: 1,1 x 1,1 = 1,21.
    # Sem rebalancear seria 0,9 + 0,1 x 4 = 1,30.
    d = [date(2017, 12, 28), date(2018, 1, 31), date(2018, 2, 28)]
    con = montar(d, btc=[100, 200, 400])
    assert valor(con, """SELECT retorno_acumulado FROM an_resumo
                         WHERE serie = '90% CDI / 10% Bitcoin'""") == pytest.approx(0.21)


def test_carteira_100_cdi_igual_ao_cdi():
    d = seguidos(70)
    con = montar(d, cdi={x: 0.05 for x in d})
    a, b = [valor(con, f"SELECT retorno_acumulado FROM an_resumo WHERE serie = '{s}'")
            for s in ("CDI", "100% CDI")]
    assert a == pytest.approx(b, rel=1e-12)


def test_correlacao_extremos():
    con = montar(seguidos(5), ibov=[100, 110, 99, 108.9, 98.01], btc=[100, 110, 99, 108.9, 98.01],
                 eth=[100, 90, 99, 89.1, 98.01])
    ib, ie = con.execute("SELECT ibovespa_bitcoin, ibovespa_ethereum FROM an_correlacao "
                         "WHERE periodo = 'Período todo'").fetchone()
    assert ib == pytest.approx(1) and ie == pytest.approx(-1)


def test_janelas_de_252_pregoes():
    # Ativo parado e depois um salto no último dia: 1 de 2 janelas supera o CDI (zero).
    con = montar(seguidos(254), ibov=[100.0] * 253 + [110.0])
    assert con.execute("SELECT janelas, pct_superou_cdi FROM an_janelas "
                       "WHERE serie = 'Ibovespa'").fetchone() == (2, 0.5)


def test_falha_e_registrada_e_nao_preenchida():
    d = seguidos(4)
    con = montar(d, ibov=[100, None, 120, 120])
    assert valor(con, "SELECT count(*) FROM base_diaria") == 3
    assert valor(con, "SELECT ocorrencias FROM qualidade_resumo "
                      "WHERE verificacao = 'Pregão sem Ibovespa'") == 1
    assert valor(con, "SELECT retorno FROM fato_diario WHERE serie = 'Ibovespa' "
                      f"AND data = DATE '{d[2]}'") == pytest.approx(0.2)
