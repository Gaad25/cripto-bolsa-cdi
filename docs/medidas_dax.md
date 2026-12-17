# Medidas DAX

Todas ficam na tabela `_Medidas`. As métricas são calculadas em DAX sobre `fato_diario` e reagem ao filtro de datas. A **Conferência**, no rodapé da primeira página, compara seis delas com o SQL em todas as séries.

Os pregões, o CDI acumulado e os índices vêm prontos do SQL, porque dependem de calendário e de ordem dos dias. Retorno, volatilidade e Sharpe ficam em DAX, porque precisam ser recalculados a cada filtro.

## Retorno

### Base do Período

Pregão que serve de base 1: o último antes do período filtrado. Sem filtro, é 28/12/2017. Sem isso, o retorno do primeiro dia do período sumiria.

```dax
Base do Período =
VAR Inicio =
    CALCULATE ( MIN ( fato_diario[Data] ), ALLSELECTED ( dim_data ) )
VAR Anterior =
    CALCULATE (
        MAX ( fato_diario[Data] ),
        REMOVEFILTERS ( dim_data ),
        fato_diario[Data] < Inicio
    )
RETURN
    COALESCE ( Anterior, Inicio )
```

### Índice Final

Índice da série no último pregão do contexto. Só funciona com uma série por vez.

```dax
Índice Final =
VAR Ultimo = MAX ( fato_diario[Data] )
RETURN
    IF (
        HASONEVALUE ( dim_serie[Série] ),
        CALCULATE ( MAX ( fato_diario[Índice] ), fato_diario[Data] = Ultimo )
    )
```

### Índice Inicial

Índice da série na base do período.

```dax
Índice Inicial =
VAR Base = [Base do Período]
RETURN
    IF (
        HASONEVALUE ( dim_serie[Série] ),
        CALCULATE (
            MAX ( fato_diario[Índice] ),
            REMOVEFILTERS ( dim_data ),
            fato_diario[Data] = Base
        )
    )
```

### Retorno Acumulado

Quanto a série rendeu entre a base e o fim do período, em reais.

```dax
Retorno Acumulado =
VAR Fim = [Índice Final]
RETURN
    IF ( NOT ISBLANK ( Fim ), DIVIDE ( Fim, [Índice Inicial] ) - 1 )
```

### Pregões

Retornos diários no período. É o expoente da anualização.

```dax
Pregões =
COUNT ( fato_diario[Retorno] )
```

### Retorno Anualizado

Retorno acumulado convertido para ano de 252 pregões, com juros compostos. Em períodos menores que um ano o número exagera: prefira o acumulado.

```dax
Retorno Anualizado =
VAR Fator = 1 + [Retorno Acumulado]
VAR Dias = [Pregões]
RETURN
    IF ( Dias > 0, POWER ( Fator, 252 / Dias ) - 1 )
```

### Valor de R$ 100

Quanto valeriam R$ 100 aplicados na base do período. Sem custos nem impostos.

```dax
Valor de R$ 100 =
VAR Fim = [Índice Final]
RETURN
    IF ( NOT ISBLANK ( Fim ), 100 * DIVIDE ( Fim, [Índice Inicial] ) )
```

## Risco

### Volatilidade

Desvio-padrão amostral dos retornos diários, anualizado pela raiz de 252.

```dax
Volatilidade =
STDEV.S ( fato_diario[Retorno] ) * SQRT ( 252 )
```

### Volatilidade Móvel 60d

Volatilidade dos 60 pregões que terminam na data. Em branco nos primeiros 59. Calculada no SQL.

```dax
Volatilidade Móvel 60d =
IF (
    HASONEVALUE ( dim_serie[Série] ),
    MAX ( fato_diario[Volatilidade 60d] )
)
```

### Queda desde o Topo

Distância até o maior valor já atingido desde 28/12/2017. O topo não recomeça quando o período é filtrado.

```dax
Queda desde o Topo =
IF (
    HASONEVALUE ( dim_serie[Série] ),
    MIN ( fato_diario[Drawdown] )
)
```

### Maior Queda

Pior queda desde o topo entre os pregões do período. O topo pode ser anterior ao período filtrado.

```dax
Maior Queda =
MIN ( fato_diario[Drawdown] )
```

### Sharpe

Média do excesso diário sobre o CDI dividida pelo desvio desse excesso, anualizada pela raiz de 252. Fica em branco para o CDI, que não tem excesso sobre ele mesmo.

```dax
Sharpe =
VAR Desvio = STDEV.S ( fato_diario[Excesso] )
RETURN
    IF ( Desvio > 1E-9, DIVIDE ( AVERAGE ( fato_diario[Excesso] ), Desvio ) * SQRT ( 252 ) )
```

## Comparação com o CDI

### % Janelas acima do CDI

Parcela das janelas de 252 pregões em que a série rendeu mais que o CDI. As janelas se sobrepõem, então não são observações independentes. O filtro de datas vale para o fim da janela.

```dax
% Janelas acima do CDI =
DIVIDE ( SUM ( janelas_12m[Superou o CDI] ), COUNTROWS ( janelas_12m ) )
```

## Correlação

### Correlação Móvel 60d

Correlação dos 60 retornos diários que terminam na data. Precisa de um par por vez.

```dax
Correlação Móvel 60d =
IF (
    HASONEVALUE ( correlacao_movel[Par] ),
    MAX ( correlacao_movel[Correlação] )
)
```

## Cartões

### Retorno a.a. CDI

Retorno anualizado do CDI no período.

```dax
Retorno a.a. CDI =
CALCULATE ( [Retorno Anualizado], dim_serie[Série] = "CDI" )
```

### Retorno a.a. Ibovespa

Retorno anualizado do Ibovespa no período.

```dax
Retorno a.a. Ibovespa =
CALCULATE ( [Retorno Anualizado], dim_serie[Série] = "Ibovespa" )
```

### Retorno a.a. Bitcoin

Retorno anualizado do Bitcoin em reais no período.

```dax
Retorno a.a. Bitcoin =
CALCULATE ( [Retorno Anualizado], dim_serie[Série] = "Bitcoin" )
```

### Retorno a.a. Ethereum

Retorno anualizado do Ethereum em reais no período.

```dax
Retorno a.a. Ethereum =
CALCULATE ( [Retorno Anualizado], dim_serie[Série] = "Ethereum" )
```

### Detalhe CDI

Volatilidade e maior queda do CDI no período, em texto, para o rodapé do cartão.

```dax
Detalhe CDI =
CALCULATE (
    "Volatilidade " & FORMAT ( [Volatilidade], "0.0%" )
        & "   |   Maior queda " & FORMAT ( [Maior Queda], "0.0%" ),
    dim_serie[Série] = "CDI"
)
```

### Detalhe Ibovespa

Volatilidade e maior queda do Ibovespa no período, em texto, para o rodapé do cartão.

```dax
Detalhe Ibovespa =
CALCULATE (
    "Volatilidade " & FORMAT ( [Volatilidade], "0.0%" )
        & "   |   Maior queda " & FORMAT ( [Maior Queda], "0.0%" ),
    dim_serie[Série] = "Ibovespa"
)
```

### Detalhe Bitcoin

Volatilidade e maior queda do Bitcoin no período, em texto, para o rodapé do cartão.

```dax
Detalhe Bitcoin =
CALCULATE (
    "Volatilidade " & FORMAT ( [Volatilidade], "0.0%" )
        & "   |   Maior queda " & FORMAT ( [Maior Queda], "0.0%" ),
    dim_serie[Série] = "Bitcoin"
)
```

### Detalhe Ethereum

Volatilidade e maior queda do Ethereum no período, em texto, para o rodapé do cartão.

```dax
Detalhe Ethereum =
CALCULATE (
    "Volatilidade " & FORMAT ( [Volatilidade], "0.0%" )
        & "   |   Maior queda " & FORMAT ( [Maior Queda], "0.0%" ),
    dim_serie[Série] = "Ethereum"
)
```

## Conferência

### Diferença para o SQL

Maior diferença absoluta entre o DAX e o SQL, entre todas as séries e seis métricas. Só vale sem filtro de datas.

```dax
Diferença para o SQL =
MAXX (
    ALL ( dim_serie[Série], dim_serie[ordem] ),
    VAR Acumulado = ABS ( [Retorno Acumulado] - CALCULATE ( MAX ( conferencia_sql[Retorno acumulado SQL] ) ) )
    VAR Anualizado = ABS ( [Retorno Anualizado] - CALCULATE ( MAX ( conferencia_sql[Retorno anualizado SQL] ) ) )
    VAR Vol = ABS ( [Volatilidade] - CALCULATE ( MAX ( conferencia_sql[Volatilidade SQL] ) ) )
    VAR Queda = ABS ( [Maior Queda] - CALCULATE ( MAX ( conferencia_sql[Maior queda SQL] ) ) )
    VAR IndiceSharpe = ABS ( [Sharpe] - CALCULATE ( MAX ( conferencia_sql[Sharpe SQL] ) ) )
    VAR Janelas = ABS ( [% Janelas acima do CDI] - CALCULATE ( MAX ( conferencia_sql[% janelas SQL] ) ) )
    RETURN
        MAX ( MAX ( MAX ( Acumulado, Anualizado ), MAX ( Vol, Queda ) ), MAX ( IndiceSharpe, Janelas ) )
)
```

### Conferência com o SQL

Mostra se as medidas do painel batem com o SQL, com tolerância de 0,000001.

```dax
Conferência com o SQL =
VAR Filtrado =
    COUNTROWS ( ALLSELECTED ( dim_data ) ) < COUNTROWS ( ALL ( dim_data ) )
VAR SemDados = ISEMPTY ( ALL ( fato_diario ) ) || ISEMPTY ( ALL ( conferencia_sql ) )
RETURN
    SWITCH (
        TRUE (),
        SemDados, "Conferência: sem dados, atualize",
        Filtrado, "Conferência: limpe o filtro de datas",
        [Diferença para o SQL] < 0.000001, "Conferência: Painel = SQL",
        "Conferência: DIVERGÊNCIA"
    )
```
