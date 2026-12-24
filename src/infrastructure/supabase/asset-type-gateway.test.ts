import { describe, expect, it, vi } from 'vitest'
import type { AppSupabaseClient } from '@/infrastructure/supabase/client'
import {
  createAssetTypeGateway,
  type AssetTypeGateway,
} from '@/infrastructure/supabase/asset-type-gateway'
import {
  assetTypeSchema,
  createAssetTypeInputSchema,
  updateAssetTypeInputSchema,
} from '@/shared/assets/assets'

const id = '11111111-1111-4111-8111-111111111111'
const correlationId = '33333333-3333-4333-8333-333333333333'
const timestamp = '2026-09-28T12:00:00.000Z'
const context = {
  reason: 'cadastro inicial',
  correlationId,
  idempotencyKey: 'w5b2-command-0001',
}
const rpcContext = {
  reason: context.reason,
  correlation_id: correlationId,
  idempotency_key: context.idempotencyKey,
}
const versioned = { id, expectedVersion: 1, ...context }
const versionedArgs = { id, expected_version: 1, ...rpcContext }
const fields = [
  {
    key: 'serial',
    label: 'Número de série',
    type: 'STRING' as const,
    required: true,
    nullable: false,
    pattern: 'ASSET_IDENTIFIER' as const,
  },
]
const definition = {
  definition_schema_version: 1 as const,
  asset_type_id: id,
  revision: 1,
  fields,
}
const result = {
  id,
  version: 2,
  status: 'ACTIVE',
  current_revision: 1,
  command_correlation_id: correlationId,
}
const listRow = {
  id,
  name: 'Bomba',
  description: null,
  status: 'ACTIVE',
  current_revision: 1,
  version: 1,
  created_at: timestamp,
  updated_at: timestamp,
}
const detailRow = {
  ...listRow,
  specification_definition: definition,
  revisions: [
    {
      revision: 1,
      definition_schema_version: 1,
      specification_definition: definition,
      created_at: timestamp,
    },
  ],
}

function setup(data: unknown, error: unknown = null) {
  const rpc = vi.fn().mockResolvedValue({ data, error })
  const from = vi.fn()
  return {
    gateway: createAssetTypeGateway({ rpc, from } as unknown as AppSupabaseClient),
    rpc,
    from,
  }
}

interface Case {
  readonly name: keyof AssetTypeGateway
  readonly rpc: string
  readonly args: Readonly<Record<string, unknown>>
  readonly response: unknown
  readonly invoke: (gateway: AssetTypeGateway) => Promise<unknown>
}

const cases: readonly Case[] = [
  {
    name: 'createAssetType',
    rpc: 'create_asset_type',
    args: {
      name: 'Bomba',
      description: null,
      specification_fields: fields,
      ...rpcContext,
    },
    response: result,
    invoke: (gateway) =>
      gateway.createAssetType({
        name: 'Bomba',
        description: null,
        specificationFields: fields,
        ...context,
      }),
  },
  {
    name: 'updateAssetType',
    rpc: 'update_asset_type',
    args: {
      ...versionedArgs,
      name: 'Bomba',
      description: null,
      specification_fields: null,
    },
    response: result,
    invoke: (gateway) =>
      gateway.updateAssetType({
        name: 'Bomba',
        description: null,
        specificationFields: null,
        ...versioned,
      }),
  },
  {
    name: 'inactivateAssetType',
    rpc: 'inactivate_asset_type',
    args: versionedArgs,
    response: { ...result, status: 'INACTIVE' },
    invoke: (gateway) => gateway.inactivateAssetType(versioned),
  },
  {
    name: 'reactivateAssetType',
    rpc: 'reactivate_asset_type',
    args: versionedArgs,
    response: result,
    invoke: (gateway) => gateway.reactivateAssetType(versioned),
  },
  {
    name: 'listAssetTypes',
    rpc: 'list_asset_types',
    args: {
      search_text: 'bom',
      status_filter: 'ACTIVE',
      result_limit: 10,
      result_offset: 2,
    },
    response: [listRow],
    invoke: (gateway) =>
      gateway.listAssetTypes({
        searchText: 'bom',
        status: 'ACTIVE',
        limit: 10,
        offset: 2,
      }),
  },
  {
    name: 'getAssetType',
    rpc: 'get_asset_type',
    args: { target_id: id },
    response: [detailRow],
    invoke: (gateway) => gateway.getAssetType(id),
  },
  {
    name: 'lookupAssetTypes',
    rpc: 'lookup_asset_types',
    args: { search_text: null, result_limit: 20 },
    response: [{ id, name: 'Bomba' }],
    invoke: (gateway) => gateway.lookupAssetTypes(),
  },
]

describe('W5B.2 Asset Type gateway', () => {
  it('exposes exactly the four commands and three reads', () => {
    const { gateway } = setup([])
    expect(Object.keys(gateway)).toEqual(cases.map(({ name }) => name))
  })

  it.each(cases)('$name calls $rpc with exact arguments', async (testCase) => {
    const { gateway, rpc, from } = setup(testCase.response)
    await testCase.invoke(gateway)
    expect(rpc).toHaveBeenCalledWith(testCase.rpc, testCase.args)
    expect(from).not.toHaveBeenCalled()
  })

  it('rejects invalid command input before calling the RPC', () => {
    const { gateway, rpc } = setup(result)
    expect(() =>
      gateway.createAssetType({
        name: 'Bomba',
        description: null,
        specificationFields: [
          { ...fields[0]!, pattern: '^[A-Z]+$' as never },
        ],
        ...context,
      }),
    ).toThrow()
    expect(rpc).not.toHaveBeenCalled()
  })

  it('maps authorization and conflict errors without exposing raw payloads', async () => {
    const denied = setup(null, { code: '42501', message: 'AUTHORIZATION_DENIED' })
    await expect(denied.gateway.lookupAssetTypes()).rejects.toMatchObject({
      code: 'AUTHORIZATION_DENIED',
      category: 'forbidden',
    })
    const conflict = setup(null, {
      code: '23505',
      message: 'duplicate key value violates unique constraint',
    })
    await expect(
      conflict.gateway.createAssetType({
        name: 'Bomba',
        description: null,
        specificationFields: fields,
        ...context,
      }),
    ).rejects.toMatchObject({ category: 'conflict' })
  })

  it('rejects a detail response whose definition does not match the revision', () => {
    expect(
      assetTypeSchema.safeParse({
        ...detailRow,
        current_revision: 2,
      }).success,
    ).toBe(false)
  })

  it('requires fields on create and allows metadata-only update', () => {
    expect(
      createAssetTypeInputSchema.safeParse({
        name: 'Bomba',
        description: null,
        ...context,
      }).success,
    ).toBe(false)
    expect(
      updateAssetTypeInputSchema.safeParse({
        name: 'Bomba',
        description: null,
        specificationFields: null,
        ...versioned,
      }).success,
    ).toBe(true)
  })
})
