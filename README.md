# Looi Livre

App próprio para o robô **LOOI** (TangibleFuture), sem mensalidade. Ele roda no iPhone encaixado no robô.

## O que ele faz

- **Rosto animado:** olhos com brilho que piscam, olham em volta e seguem o seu rosto pela câmera frontal. São 14 expressões (feliz, rindo, triste, bravo, surpreso, assustado, sonolento, dormindo, pensativo, apaixonado, curioso, confuso, ouvindo e irritado).
- **Ativação por voz:** diga "Ok Looi" (ou "Ok, Looi, que horas são?" de uma vez). Ele fica esperando a frase o tempo todo, usando o reconhecimento de voz do próprio iPhone.
- **Conversa por voz em português:** diga "Ok Looi" ou toque no rosto e fale. O iPhone transcreve, a IA responde e o iPhone fala a resposta.
- **IA com a sua chave:** Google Gemini (tem faixa grátis) ou OpenAI (paga por uso).
- **Corpo:** anda, gira, mexe a cabeça e liga a lanterna pelo Bluetooth. A IA escolhe gestos que combinam com o que está falando.
- **Sensores:** reage quando você toca nos lados ou na frente, quando é levantado e quando chega na beirada da mesa. Na beirada ele para sozinho.
- **Memória:** guarda fatos importantes que você contar.
- **Visão:** pergunte "o que você está vendo?" e ele manda uma foto da câmera frontal para a IA.
- **Vida própria:** olhares, gestos de vez em quando e dorme quando fica parado (acorda com toque ou ao ver você).

## Como o app é gerado

O GitHub Actions compila o projeto num Mac na nuvem (`.github/workflows/build.yml`) e publica o arquivo `LooiLivre.ipa` na página **Releases** do repositório. Esse arquivo se instala no iPhone pelo Windows com o **Sideloadly**.

## Protocolo do robô

Baseado em projetos abertos da comunidade: andrey-tut/LOOI-Robot, Dan1el0sky/Looi-Robot, lazybodybuilder/Looi e SOOPERCHARGE.

- Serviço `00FF`.
- `FED0`: movimento `[velocidade, giro]`, de -127 a 127, enviado repetidamente.
- `FED1`: cabeça, de 0 (cima) a 255 (baixo).
- `FED2`: lanterna.
- `FED8`: bateria.
- `FED9`: sensores.
- `FEDA`/`FEF0`: aperto de mão.

Projeto não oficial, sem vínculo com a TangibleFuture. Use por sua conta.
