import { describe, expect, it, vi } from 'vitest'
import type { AppSupabaseClient } from '@/infrastructure/supabase/client'
import { createAssetGateway, type AssetGateway } from '@/infrastructure/supabase/asset-gateway'
import {
  assetSchema,
  createAssetInputSchema,
  updateAssetInputSchema,
} from '@/shared/assets/assets'

const id = '11111111-1111-4111-8111-111111111111'
const typeId = '22222222-2222-4222-8222-222222222222'
const aliasId = '44444444-4444-4444-8444-444444444444'
const correlationId = '33333333-3333-4333-8333-333333333333'
const timestamp = '2026-09-28T12:00:00.000Z'
const context = {
  reason: 'cadastro inicial',
  correlationId,
  idempotencyKey: 'w5b3-command-0001',
}
const rpcContext = {
  reason: context.reason,
  correlation_id: correlationId,
  idempotency_key: context.idempotencyKey,
}
const definition = {
  definition_schema_version: 1 as const,
  asset_type_id: typeId,
  revision: 2,
  fields: [
    {
      key: 'serial',
      label: 'Número de série',
      type: 'STRING' as const,
      required: true,
      nullable: false,
    },
  ],
}
const result = {
  id,
  code: 'AT-00001',
  version: 1,
  registration_status: 'ACTIVE',
  operational_condition: 'OPERATIONAL',
  asset_type_id: typeId,
  asset_type_revision: 2,
  command_correlation_id: correlationId,
}
const listRow = {
  id,
  code: 'AT-00001',
  name: 'Bomba 01',
  description: null,
  asset_type_id: typeId,
  asset_type_revision: 2,
  parent_asset_id: null,
  location_id: null,
  cost_center_id: null,
  registration_status: 'ACTIVE',
  operational_condition: 'OPERATIONAL',
  version: 1,
  created_at: timestamp,
  updated_at: timestamp,
}
const detailRow = {
  ...listRow,
  specifications: { serial: 'SN-1' },
  specification_definition: definition,
  identifiers: [
    { id: aliasId, kind: 'CANONICAL', identifier: 'AT-00001', retired_at: null },
  ],
}

function setup(data: unknown, error: unknown = null) {
  const rpc = vi.fn().mockResolvedValue({ data, error })
  const from = vi.fn()
  return {
    gateway: createAssetGateway({ rpc, from } as unknown as AppSupabaseClient),
    rpc,
    from,
  }
}

interface Case {
  readonly name: keyof AssetGateway
  readonly rpc: string
  readonly args: Readonly<Record<string, unknown>>
  readonly response: unknown
  readonly invoke: (gateway: AssetGateway) => Promise<unknown>
}

const cases: readonly Case[] = [
  {
    name: 'createAsset',
    rpc: 'create_asset',
    args: {
      name: 'Bomba 01',
      description: null,
      asset_type_id: typeId,
      parent_asset_id: null,
      location_id: null,
      cost_center_id: null,
      operational_condition: 'OPERATIONAL',
      specifications: { serial: 'SN-1' },
      aliases: ['BOMBA-01'],
      ...rpcContext,
    },
    response: result,
    invoke: (gateway) =>
      gateway.createAsset({
        name: 'Bomba 01',
        description: null,
        assetTypeId: typeId,
        parentAssetId: null,
        locationId: null,
        costCenterId: null,
        operationalCondition: 'OPERATIONAL',
        specifications: { serial: 'SN-1' },
        aliases: ['BOMBA-01'],
        ...context,
      }),
  },
  {
    name: 'updateAsset',
    rpc: 'update_asset',
    args: {
      id,
      expected_version: 1,
      name: 'Bomba 01',
      description: null,
      location_id: null,
      cost_center_id: null,
      operational_condition: 'PARTIAL',
      specifications: { serial: 'SN-1' },
      aliases_to_add: [],
      aliases_to_retire: [aliasId],
      ...rpcContext,
    },
    response: { ...result, version: 2, operational_condition: 'PARTIAL' },
    invoke: (gateway) =>
      gateway.updateAsset({
        id,
        expectedVersion: 1,
        name: 'Bomba 01',
        description: null,
        locationId: null,
        costCenterId: null,
        operationalCondition: 'PARTIAL',
        specifications: { serial: 'SN-1' },
        aliasesToAdd: [],
        aliasesToRetire: [aliasId],
        ...context,
      }),
  },
  {
    name: 'listAssets',
    rpc: 'list_assets',
    args: {
      search_text: null,
      registration_status_filter: null,
      asset_type_id_filter: null,
      result_limit: 50,
      result_offset: 0,
    },
    response: [listRow],
    invoke: (gateway) => gateway.listAssets(),
  },
  {
    name: 'getAsset',
    rpc: 'get_asset',
    args: { target_id: id },
    response: [detailRow],
    invoke: (gateway) => gateway.getAsset(id),
  },
  {
    name: 'lookupAssets',
    rpc: 'lookup_assets',
    args: { search_text: null, result_limit: 20 },
    response: [
      {
        id,
        code: 'AT-00001',
        name: 'Bomba 01',
        registration_status: 'ACTIVE',
        operational_condition: 'OPERATIONAL',
      },
    ],
    invoke: (gateway) => gateway.lookupAssets(),
  },
]

describe('W5B.3 Asset gateway', () => {
  it('exposes exactly the two commands and three reads', () => {
    const { gateway } = setup([])
    expect(Object.keys(gateway)).toEqual(cases.map(({ name }) => name))
  })

  it.each(cases)('$name calls $rpc with exact arguments', async (testCase) => {
    const { gateway, rpc, from } = setup(testCase.response)
    await testCase.invoke(gateway)
    expect(rpc).toHaveBeenCalledWith(testCase.rpc, testCase.args)
    expect(from).not.toHaveBeenCalled()
  })

  it('rejects reserved canonical aliases and duplicate normalized aliases', () => {
    const base = {
      name: 'Bomba 01',
      description: null,
      assetTypeId: typeId,
      parentAssetId: null,
      locationId: null,
      costCenterId: null,
      operationalCondition: 'OPERATIONAL' as const,
      specifications: { serial: 'SN-1' },
      ...context,
    }
    expect(
      createAssetInputSchema.safeParse({ ...base, aliases: ['at-00002'] })
        .success,
    ).toBe(false)
    expect(
      createAssetInputSchema.safeParse({
        ...base,
        aliases: ['Bomba  01', 'bomba 01'],
      }).success,
    ).toBe(false)
    expect(
      updateAssetInputSchema.safeParse({
        id,
        expectedVersion: 1,
        name: 'Bomba 01',
        description: null,
        locationId: null,
        costCenterId: null,
        operationalCondition: 'OPERATIONAL',
        specifications: { serial: 'SN-1' },
        aliasesToAdd: [],
        aliasesToRetire: [],
        parentAssetId: id,
        ...context,
      }).success,
    ).toBe(false)
  })

  it('rejects a detail response without the canonical identifier', () => {
    expect(
      assetSchema.safeParse({ ...detailRow, identifiers: [] }).success,
    ).toBe(false)
    expect(
      assetSchema.safeParse({
        ...detailRow,
        identifiers: [
          { id: aliasId, kind: 'CANONICAL', identifier: 'AT-00002', retired_at: null },
        ],
      }).success,
    ).toBe(false)
  })

  it('maps authorization and identifier conflict errors', async () => {
    const denied = setup(null, { code: '42501', message: 'AUTHORIZATION_DENIED' })
    await expect(denied.gateway.lookupAssets()).rejects.toMatchObject({
      code: 'AUTHORIZATION_DENIED',
      category: 'forbidden',
    })
    const conflict = setup(null, {
      code: 'P0001',
      message: 'ASSET_IDENTIFIER_CONFLICT',
    })
    await expect(
      conflict.gateway.createAsset({
        name: 'Bomba 01',
        description: null,
        assetTypeId: typeId,
        parentAssetId: null,
        locationId: null,
        costCenterId: null,
        operationalCondition: 'OPERATIONAL',
        specifications: { serial: 'SN-1' },
        aliases: [],
        ...context,
      }),
    ).rejects.toMatchObject({
      code: 'ASSET_IDENTIFIER_CONFLICT',
      category: 'conflict',
    })
  })
})
