chai = require('chai')
should = chai.should()

# Each cluster worker keeps the licence in memory. startLicenseRefresh re-reads the stored key, so a worker
# that missed a save in the UI catches up. The model is replaced in the require cache, no database.
modelPath = require.resolve('../../src/models/system_setting')
licensePath = require.resolve('../../src/utils/license')

describe 'license refresh', ->
  stored = null
  previousModel = null
  license = null

  before ->
    previousModel = require.cache[modelPath]
    require.cache[modelPath] = { id: modelPath, filename: modelPath, loaded: true, exports: {
      findOne: -> { exec: (cb) -> cb(null, if stored then { license_key: stored } else null) }
    } }
    delete require.cache[licensePath]
    license = require('../../src/utils/license')

  after ->
    delete require.cache[licensePath]
    if previousModel then require.cache[modelPath] = previousModel else delete require.cache[modelPath]

  it 'a worker with an old state takes the stored key on the next refresh', (done) ->
    license.setCachedState(license.validateLicense(null))
    license.getLicenseState().features.should.deep.equal []
    stored = 'not-a-valid-key'
    timer = license.startLicenseRefresh(10)
    setTimeout (->
      clearInterval(timer)
      license.getRawToken().should.equal 'not-a-valid-key'
      license.getLicenseState().valid.should.equal false
      done()
    ), 80
    return

  it 'the timer does not keep the process alive', ->
    timer = license.startLicenseRefresh(60000)
    stillRefs = timer.hasRef()
    clearInterval(timer)
    stillRefs.should.equal false
    return
