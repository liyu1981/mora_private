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
end
