defmodule Mora.Fields.EncryptedBinary do
  use Cloak.Ecto.Binary, vault: Mora.Vault
end
