Loci Arena — Como abrir no macOS (Build de Testes)
====================================================

Ao tentar abrir o "Loci Arena.app" pela primeira vez, o macOS pode exibir o aviso:

  "O Item Loci Arena Não Foi Aberto — A Apple não pôde verificar se o item
   Loci Arena está livre de algum malware..."

Isso acontece porque esta é uma build interna de testes e não possui assinatura
paga do Apple Developer Program / Notarization da Apple.

Para liberar o aplicativo (é necessário fazer isso apenas uma vez):

--------------------------------------------------------------------
Opção 1 — Pelo macOS (sem usar o Terminal, macOS Sequoia 15+)
--------------------------------------------------------------------
1. Tente abrir o "Loci Arena.app" normalmente e clique em "OK" no aviso.
2. Abra: Ajustes do Sistema -> Privacidade e Segurança.
3. Role até a seção "Segurança" e clique em "Abrir Mesmo Assim" (Open Anyway)
   ao lado do aviso do Loci Arena.
4. Confirme com sua senha ou Touch ID.

(Em versões anteriores ao macOS Sequoia, você também pode clicar com o botão
direito no "Loci Arena.app" e escolher "Abrir".)

--------------------------------------------------------------------
Opção 2 — Pelo Terminal (remove a quarentena em 1 comando)
--------------------------------------------------------------------
Execute o comando abaixo substituindo pelo caminho onde o app está salvo:

  xattr -dr com.apple.quarantine "/caminho/para/Loci Arena.app"

Dica prática: digite `xattr -dr com.apple.quarantine ` (com um espaço no final),
arraste o ícone do "Loci Arena.app" para dentro da janela do Terminal e
pressione Enter.

Se você já moveu o aplicativo para a pasta Aplicativos:

  xattr -dr com.apple.quarantine "/Applications/Loci Arena.app"

Depois de fazer qualquer uma das opções acima, o jogo abrirá normalmente com
duplo clique nas próximas execuções.
