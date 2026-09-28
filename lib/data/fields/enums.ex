defmodule Mora.Fields.Enums do
  import Mora.Fields.TypeEnum

  defenum(
    ActiveStatus,
    %{
      active: 0,
      inactive: 1,
      archived: 2
    }
  )

  defenum(
    AdCostModel,
    %{
      cpm: 0,
      cpc: 1,
      cpa: 2,
      ocpm: 3
    }
  )

  defenum(
    SpendKind,
    %{
      impression: 0,
      click: 1,
      action: 2,
      adjustment: 3
    }
  )

  defenum(
    ReservationStatus,
    %{
      # budget is held but nothing has been charged yet
      reserved: 0,
      # an impression arrived; the hold became spend
      committed: 1,
      # the request failed or was abandoned; the hold was returned
      released: 2,
      # swept after the TTL without an impression
      expired: 3
    }
  )
end
