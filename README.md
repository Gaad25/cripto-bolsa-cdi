# Crypto, stocks and the CDI: was the risk worth it?

[![tests](https://github.com/Gaad25/cripto-bolsa-cdi/actions/workflows/tests.yml/badge.svg)](https://github.com/Gaad25/cripto-bolsa-cdi/actions/workflows/tests.yml)
![Python 3.12](https://img.shields.io/badge/Python-3.12-257de0)
![DuckDB](https://img.shields.io/badge/DuckDB-SQL-f2a600)
![Power BI](https://img.shields.io/badge/Power%20BI-DAX-f47230)
[![License: MIT](https://img.shields.io/badge/License-MIT-667085)](LICENSE)

![Dashboard overview](docs/img/visao_geral.png)

**How much risk did a Brazilian investor take in crypto and in stocks, compared with the CDI, and was that risk rewarded?**

The CDI is Brazil's interbank overnight rate and the usual benchmark for low-risk investments. This project compares it with the Ibovespa (the main Brazilian stock index), Bitcoin and Ethereum, all in Brazilian reais, from January 2018 to November 2026.

It is a historical risk analysis. It does not forecast prices and is not investment advice.

**Stack:** Python · DuckDB · SQL · Power BI (`.pbip`, documented DAX) · pytest

## Three findings

1. **Stocks barely paid for their risk.** The Ibovespa returned 10.1% a year against 9.4% for the CDI: 0.75 percentage points more, with a 47% drawdown on the way.
2. **Bitcoin paid more, but the answer depends on when you started.** It returned 24.5% a year in reais, with a 78% drawdown that took 625 days to recover from its low. An investor who started in January 2022 earned 4.8% a year, against 13.1% for the CDI.
3. **A small position changed the result without a large drawdown.** A 95% CDI / 5% Bitcoin portfolio returned 11.3% a year with a maximum drawdown of 3.4%, before costs and taxes. Since January 2025 it has trailed the CDI: 12.5% against 14.4% a year.

| 2018-01 to 2026-11, in BRL | Annual return | Volatility | Max drawdown | Sharpe | 12-month windows above the CDI |
|---|---|---|---|---|---|
| CDI | 9.4% | 0.3% | none | n/a | n/a |
| Ibovespa | 10.1% | 23.6% | -46.8% | 0.15 | 51% |
| Bitcoin | 24.5% | 63.6% | -78.2% | 0.52 | 64% |
| Ethereum | 16.4% | 83.6% | -92.2% | 0.49 | 53% |
| 95% CDI / 5% Bitcoin | 11.3% | 3.2% | -3.4% | 0.54 | 67% |
| 90% CDI / 10% Bitcoin | 13.0% | 6.4% | -7.3% | 0.54 | 66% |

Two more results worth knowing:

- **Currency effect:** Bitcoin returned 308% in dollars and 584% in reais. On a log scale, about 27% of the result in reais came from the dollar (39% for Ethereum).
- **Correlation:** the daily correlation between the Ibovespa and Bitcoin was 0.13 over the whole period, 0.57 in March 2020 (22 sessions) and 0.23 in 2022.

All numbers are in [`resultados/`](resultados), written by the pipeline.

## Dashboard

Three pages, in Portuguese, with a date filter that recalculates returns, volatility and Sharpe ratio. The overview is at the top of this README.

![Risk and drawdowns](docs/img/risco_quedas.png)
![Correlation and portfolios](docs/img/correlacao_carteiras.png)

## How to run

Requires Windows, Python 3.12 and, for the dashboard, Power BI Desktop.

```bat
rodar_tudo.bat
```

This creates the virtual environment, runs the tests, downloads the data, builds the DuckDB database and exports the results. It can be run again at any time without duplicating data. To reproduce the numbers above, fix the end date:

```bat
rodar_tudo.bat --fim 2026-11-30
```

Then open `powerbi/CriptoBolsaCDI.pbip` and click **Refresh**. If the project is not in `E:\cripto-bolsa-cdi`, change the `PastaDados` parameter under **Transform data**.

On other systems: `pip install -r requirements.txt`, `python -m pytest`, `python -m src.rodar`.

## How it works

```mermaid
flowchart LR
    A[Central Bank API<br>CDI, USD/BRL] --> C[(DuckDB<br>raw)]
    B[Yahoo Finance<br>Ibovespa, BTC, ETH] --> C
    K[B3 trading calendar] --> C
    C -->|01_base.sql| D[Aligned calendar<br>and gap log]
    D -->|02_series.sql| E[Indices and portfolios]
    E -->|03_analises.sql| F[Analyses]
    F -->|04_painel.sql| G[Power BI]
    F --> H[resultados/*.csv]
```

Raw data is not published here. The code downloads it.

```text
src/          data collection, modelling and the entry point
sql/          the four SQL steps, in the order they run
tests/        pytest, with examples worked out by hand
powerbi/      dashboard as a Power BI project (.pbip)
resultados/   results as CSV
docs/         DAX documentation and screenshots
```

## Methodology

- **Currency:** crypto prices in dollars are converted with the Central Bank's PTAX selling rate of the same day.
- **Calendar:** crypto trades every day and the exchange does not. Everything is aligned to B3 sessions before returns are computed, and annualized with 252 days.
- **CDI:** compounded on its own calendar first, then read on B3 sessions. This keeps the interest of days when the exchange was closed but the CDI accrued. The rate of day D accrues from D to the next business day.
- **Gaps:** no price is filled in. If one asset has no price in a session, that session is dropped for all of them and logged. There was one case in 2,215 sessions: the Ibovespa on 2020-11-20. A Yahoo price for 2017-12-29, when the exchange was closed, was ignored.
- **Drawdown:** based on closing prices in B3 sessions. Including weekends does not change Bitcoin's maximum drawdown and moves Ethereum's from -92.2% to -92.7%.
- **Sharpe ratio:** mean daily excess return over the CDI divided by its standard deviation, times the square root of 252.
- **12-month windows:** 252 sessions, one window ending on each session.
- **Portfolios:** rebalanced on the last session of each month.

### Checks

- The SQL is tested with pytest against examples worked out by hand, including drawdown, compounded CDI and volatility.
- The main metrics were recomputed in pandas from the raw data and matched the SQL.
- The dashboard recalculates the metrics in DAX, and a check at the bottom of the first page compares them with the SQL. The measures are documented in [`docs/medidas_dax.md`](docs/medidas_dax.md).

## Limitations

- **Start date matters.** January 2018 is just after a Bitcoin peak. Other start dates give different answers, as finding 2 shows.
- **Short history.** With under nine years of data, the standard error of a Sharpe ratio is about 0.35, so the differences between assets are not statistically conclusive.
- **Overlapping windows.** The 1,963 twelve-month windows share most of their days and amount to fewer than nine independent periods.
- **Different closing times.** PTAX, B3 and the crypto daily close happen at different hours, which affects daily correlation. The weekly Ibovespa and Bitcoin correlation is 0.06.
- **No costs or taxes.** Fees, spreads and income tax are not included for any asset or portfolio.
- **Selection bias.** Bitcoin and Ethereum are in the analysis because they survived and grew. Many other coins did not.
- **Unofficial source.** Yahoo Finance data comes through `yfinance`, which is not an official API.

## Author

Gabriel Weyers · [LinkedIn](https://www.linkedin.com/in/gabrielweyers/) · [GitHub](https://github.com/Gaad25)

## License

Code under the [MIT License](LICENSE). Data belongs to its providers.
