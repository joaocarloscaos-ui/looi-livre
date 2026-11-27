# Como instalar o Looi Livre no iPhone (pelo Windows)

## Antes de começar (uma vez só)

1. **Instale o iTunes e o iCloud do site da Apple, não da Microsoft Store.**
   - Se já tiver a versão da Microsoft Store, desinstale primeiro.
   - iTunes: https://www.apple.com/itunes/download/win64
   - Instale também o iCloud para Windows do site da Apple (o link fica em https://sideloadly.io).
2. **Instale o Sideloadly:** https://sideloadly.io → Download → Windows.
3. **Ative o Modo Desenvolvedor no iPhone:** Ajustes → Privacidade e Segurança → Modo de Desenvolvedor (lá no final) → ligar. O iPhone vai reiniciar; depois confirme em "Ativar".

## Instalar o app

1. Baixe o arquivo **LooiLivre.ipa** em **Releases**, na página do repositório no GitHub (pegue o mais recente).
2. Ligue o iPhone no computador pelo cabo USB, desbloqueie a tela e toque em **Confiar** se aparecer.
3. Abra o **Sideloadly**:
   - Em **Apple account**, digite o seu e-mail da Apple. Pode ser o mesmo do iPhone, ou crie um Apple ID extra só para isso, se preferir.
   - Arraste o **LooiLivre.ipa** para o ícone de IPA.
   - Clique em **Start** e digite a senha do Apple ID. Se pedir o código de 2 fatores, digite o que aparecer no iPhone.
4. Espere aparecer **Done**.
5. No iPhone: Ajustes → Geral → **VPN e Gerenciamento de Dispositivos** → toque no seu e-mail → **Confiar**.
6. Abra o app **Looi Livre** e aceite as permissões de Bluetooth, câmera, microfone e reconhecimento de voz.

## A cada 7 dias

Com um Apple ID grátis, o app para de abrir depois de 7 dias. Para renovar, repita os passos 2 a 4 de "Instalar o app" com o mesmo arquivo. Suas configurações continuam salvas.

> Se assinar o Apple Developer Program (US$ 99/ano), a validade passa para 1 ano.

## Colocar a IA (grátis com Gemini)

1. No computador, entre em https://aistudio.google.com/apikey com sua conta Google.
2. Clique em **Create API key** e copie a chave.
3. Mande a chave para o iPhone (por exemplo, numa mensagem para você mesmo no WhatsApp) e copie.
4. No app: toque na **engrenagem** → Provedor: **Google Gemini** → cole a chave → **Testar a IA**.

Se aparecer "modelo não encontrado", troque o nome do modelo por um dos que aparecem na lista de modelos do AI Studio (os mais baratos têm "flash-lite" no nome).

## Usar no robô

1. **Feche o app oficial do LOOI** (arraste para cima na lista de apps abertos). Ele prende o Bluetooth do robô.
2. Ligue o robô e encaixe o iPhone **deitado (na horizontal)**.
3. Abra o Looi Livre. A bolinha verde no canto mostra que ele conectou.
4. Diga **"Ok Looi"** ou **toque no rosto** para conversar.

## Problemas comuns

- **Não conecta:** feche o app oficial, desligue e ligue o robô, e toque em **Conectar** no controle (ícone de controle de videogame).
- **Desconecta logo depois de conectar:** Ajustes → Movimento → **Tipo de conexão** → mude para "Clássico" ou "Com horário" e conecte de novo.
- **Os olhos olham para o lado errado:** Ajustes → Câmera → **Inverter direção do olhar**.
- **A cabeça não fica reta:** no controle, mexa a barra da cabeça até ela ficar reta e toque em **Usar como centro**.
- **"Maximum App ID limit reached" no Sideloadly:** o Apple ID grátis só permite 3 apps instalados assim. Apague um, espere alguns dias ou use outro Apple ID.
