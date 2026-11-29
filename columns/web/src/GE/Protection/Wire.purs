-- | The protection run on the wire: what the page asks, and the answer's
-- | shape around the timeline.
-- |
-- | **Provisional.** The timeline's codec is the devices package's own
-- | (`Grid.Devices.Codec.timelineCodec`), the one the API will encode with.
-- | The request and the answer's other two fields (`machines`, `devices`) have
-- | no codec anywhere yet: `devices/INTEGRATION.md`, section 4, proposes their
-- | shape and says they need "a small codec of their own". This module writes
-- | that proposal down so the page can be built. When the API defines them,
-- | in `api/` or `devices/`, delete these and import those
-- | (`columns/web/NEEDS.md`): two writers of one shape is what the codecs
-- | exist to prevent.
module GE.Protection.Wire
  ( ProtectionRequest
  , protectionRequestCodec
  , Attachment(..)
  , DeviceInfo
  , ProtectionAnswer
  , protectionAnswerCodec
  , fixtureName
  ) where

import Prelude

import Data.Argonaut.Core (Json)
import Data.Argonaut.Core as J
import Data.Codec as Codec
import Data.Codec.Argonaut as CA
import Data.Codec.Argonaut.Record as CAR
import Data.Either (Either(..), note)
import Data.Maybe (Maybe(..))
import Data.Traversable (traverse)
import Data.Tuple (Tuple(..))
import Foreign.Object as Object
import Glassbox.Codec.JSON (decodeSpec, encodeSpec)
import Glassbox.Spec (Spec)
import Grid.Devices.Codec (branchIdCodec, busIdCodec, deviceIdCodec, timelineCodec)
import Grid.Devices.Types (BranchId(..), BusId, DeviceId, Timeline)
import Data.Newtype (unwrap)
import Data.Number.Format (fixed, toStringWith)
import Data.String (joinWith)

import Grid.Types (LoadFactor, loadFactorCodec)

-- | `POST /api/protection`: take these branches out at time zero, at this
-- | operating point, with or without under-voltage load shedding.
type ProtectionRequest =
  { forcedOut :: Array BranchId
  , loadFactor :: LoadFactor
  , underVoltage :: Boolean
  }

protectionRequestCodec :: CA.JsonCodec ProtectionRequest
protectionRequestCodec = CAR.object "ProtectionRequest"
  { forcedOut: CA.array branchIdCodec
  , loadFactor: loadFactorCodec
  , underVoltage: CA.boolean
  }

-- | What a device watches: a branch or a bus. On the wire a tagged object,
-- | as `Cause` is in the devices codec.
data Attachment
  = OnBranch BranchId
  | OnBus BusId

derive instance eqAttachment :: Eq Attachment

attachmentCodec :: CA.JsonCodec Attachment
attachmentCodec = Codec.codec' decode encode
  where
  branchFields = CAR.object "OnBranch" { branch: branchIdCodec }
  busFields = CAR.object "OnBus" { bus: busIdCodec }
  encode = case _ of
    OnBranch branch -> tagged "branch" (CA.encode branchFields { branch })
    OnBus bus -> tagged "bus" (CA.encode busFields { bus })
  decode json = tagOf json >>= case _ of
    "branch" -> OnBranch <<< _.branch <$> CA.decode branchFields json
    "bus" -> OnBus <<< _.bus <$> CA.decode busFields json
    other -> Left (CA.AtKey "type" (CA.UnexpectedValue (J.fromString other)))
  tagged tag fields = case J.toObject fields of
    Just o -> J.fromObject (Object.insert "type" (J.fromString tag) o)
    Nothing -> J.fromObject (Object.singleton "type" (J.fromString tag))
  tagOf json = do
    o <- note (CA.TypeMismatch "Attachment") (J.toObject json)
    t <- note (CA.AtKey "type" CA.MissingValue) (Object.lookup "type" o)
    note (CA.AtKey "type" (CA.TypeMismatch "String")) (J.toString t)

-- | One device of the run. `machine` names an artifact in the answer's
-- | `machines`.
type DeviceInfo =
  { id :: DeviceId
  , machine :: String
  , attachment :: Attachment
  }

deviceInfoCodec :: CA.JsonCodec DeviceInfo
deviceInfoCodec = CAR.object "DeviceInfo"
  { id: deviceIdCodec
  , machine: CA.string
  , attachment: attachmentCodec
  }

-- | The answer: the artifacts the devices run (verbatim, so the page reads
-- | their state labels and deadlines from the same data the API ran), the
-- | devices, and the timeline.
type ProtectionAnswer =
  { machines :: Array (Tuple String Spec)
  , devices :: Array DeviceInfo
  , timeline :: Timeline
  }

protectionAnswerCodec :: CA.JsonCodec ProtectionAnswer
protectionAnswerCodec = CAR.object "ProtectionAnswer"
  { machines: machinesCodec
  , devices: CA.array deviceInfoCodec
  , timeline: timelineCodec
  }

-- | An object from machine name to Glassbox artifact, decoded with
-- | Glassbox's own decoder.
machinesCodec :: CA.JsonCodec (Array (Tuple String Spec))
machinesCodec = Codec.codec' decode encode
  where
  encode :: Array (Tuple String Spec) -> Json
  encode machines = J.fromObject (Object.fromFoldable (map (\(Tuple name spec) -> Tuple name (encodeSpec spec)) machines))
  decode json = do
    o <- note (CA.TypeMismatch "machines") (J.toObject json)
    traverse
      ( \(Tuple name artifact) -> case decodeSpec artifact of
          Left why -> Left (CA.AtKey name (CA.Named "Glassbox artifact" (CA.TypeMismatch why)))
          Right spec -> Right (Tuple name spec)
      )
      (Object.toUnfoldable o)

-- | What a fixture for a request is called, under `public/fixtures/protection/`.
-- | The generator (`GE.Fixture.Generate`) writes it and the loader
-- | (`GE.Data.Loader`) reads it.
fixtureName :: ProtectionRequest -> String
fixtureName request =
  "lf" <> toStringWith (fixed 2) (unwrap request.loadFactor)
    <> "-out" <> joinWith "_" (map (\(BranchId i) -> show i) request.forcedOut)
    <> (if request.underVoltage then "-uv" else "-nouv")
    <> ".json"
